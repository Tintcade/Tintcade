// Plays a trailer with its sound. Pictures and sound are pieces of fragmented
// MP4 (H.264 and AAC) that whoever started this downloads and sends: nothing
// here goes online.
//
// Every message is two 32 bit numbers, what it is and a value, in the order of
// this computer. Standard input takes:
//
//   'V' size, 'A' size   bytes of the video or the sound, which follow
//   'T' ms               all of both was sent up to there
//   'X' 0                that was the end
//   'S' 1 or 0           pause, or go on
//   'L' 0 to 100         how loud
//
// Standard output gives:
//
//   'P' ms               a picture, WIDTH * HEIGHT * 4 bytes follow as in
//                        video.cc. It is to be shown now.
//   'N' 0                the next piece is needed
//   'B' 1 or 0           waits for pieces, or goes on
//   'Q' 0                there is no way to play the sound
//   'E' 0                it is over
//
// The first piece may begin before START, which is where it begins to play.
//
//   tintcade-video --file WIDTH HEIGHT START VOLUME PATH
//
// plays a video of the user in the same way: a clip (MP4), or the folder of a
// recording with its pieces, see recorder.cc. It needs nothing but 'S' and 'L',
// and START counts as the recording does.

#include "video_pictures.h"

#include <fcntl.h>
#include <poll.h>

#include <atomic>
#include <cstring>
#include <fstream>
#include <mutex>
#include <sstream>

namespace {

// How much is asked for ahead, and when to wait for more, in milliseconds.
constexpr int kAhead = 7000;
constexpr int kTooLittle = 300;
constexpr int kEnough = 2500;
constexpr uint32_t kMostBytes = 32 << 20;

struct Trailer {
  Player picture;
  std::string folder;
  GstElement* pipeline = nullptr;
  GstElement* video = nullptr;
  GstElement* audio = nullptr;
  GstElement* volume = nullptr;
  GstClockTime start = 0;
  GstClockTime last = GST_CLOCK_TIME_NONE;
  double loud = 1;
  std::atomic<int> shown{-1};
  std::atomic<bool> heard{false};  // The sound has its place.
  // A video of the user: where its first picture is, and whether it has gone to
  // the place to start from. Pictures before that are not shown.
  bool file = false;
  int base = -1;  // Less than nothing for a clip.
  std::atomic<bool> there{true};
  std::atomic<bool> known{false};  // Which streams it has.
  std::mutex output;
};

bool read_all(void* to, size_t size) {
  auto* at = static_cast<uint8_t*>(to);
  while (size > 0) {
    const ssize_t count = read(STDIN_FILENO, at, size);
    if (count > 0) {
      at += count;
      size -= count;
    } else if (count == 0 || errno != EINTR) {
      return false;
    }
  }
  return true;
}

void tell(Trailer* trailer, char what, int value,
          const std::vector<uint8_t>* bytes = nullptr) {
  const uint32_t numbers[2] = {static_cast<uint32_t>(what),
                               static_cast<uint32_t>(value)};
  std::vector<uint8_t> head(sizeof(numbers));
  std::memcpy(head.data(), numbers, sizeof(numbers));
  const std::lock_guard<std::mutex> lock(trailer->output);
  // Without a reader there is nothing left to do.
  if (!write_all(head) || (bytes != nullptr && !write_all(*bytes))) _exit(0);
}

// Comes when the picture is due.
void on_due(GstElement*, GstBuffer* buffer, GstPad* pad, gpointer data) {
  auto* trailer = static_cast<Trailer*>(data);
  Player* player = &trailer->picture;
  GstClockTime at = GST_BUFFER_PTS(buffer);
  if (!trailer->there) {
    // The pieces of a recording only come once all streams are known.
    trailer->known = true;
    return;
  }
  if (trailer->file) {
    // Not every reader counts from nothing.
    GstEvent* event = gst_pad_get_sticky_event(pad, GST_EVENT_SEGMENT, 0);
    if (event == nullptr) return;
    const GstSegment* segment = nullptr;
    gst_event_parse_segment(event, &segment);
    at = gst_segment_to_stream_time(segment, GST_FORMAT_TIME, at);
    gst_event_unref(event);
  }
  if (!GST_CLOCK_TIME_IS_VALID(at)) return;
  // Thirty a second are enough. The first one comes twice.
  if (GST_CLOCK_TIME_IS_VALID(trailer->last) && at >= trailer->last &&
      at - trailer->last < GST_SECOND / 35) {
    return;
  }
  if (!player->known) {
    GstCaps* caps = gst_pad_get_current_caps(pad);
    const bool fine = caps != nullptr && prepare(player, caps);
    if (caps != nullptr) gst_caps_unref(caps);
    if (!fine) _exit(1);
  }
  GstVideoFrame frame;
  if (!gst_video_frame_map(&frame, &player->info, buffer, GST_MAP_READ)) _exit(1);
  convert(player, frame);
  gst_video_frame_unmap(&frame);
  trailer->last = at;
  const int ms = static_cast<int>(at / GST_MSECOND) +
                 std::max(trailer->base, 0);
  tell(trailer, 'P', ms, &player->out);
  trailer->shown = ms;
}

GstPadProbeReturn on_new_size(GstPad*, GstPadProbeInfo* probe, gpointer data) {
  if (GST_EVENT_TYPE(GST_PAD_PROBE_INFO_EVENT(probe)) == GST_EVENT_CAPS) {
    static_cast<Trailer*>(data)->picture.known = false;
  }
  return GST_PAD_PROBE_OK;
}

// The time of the pieces counts from the start of the trailer. What lies before
// the place to start from is decoded, but neither shown nor heard.
GstPadProbeReturn on_segment(GstPad*, GstPadProbeInfo* probe, gpointer data) {
  auto* event = GST_PAD_PROBE_INFO_EVENT(probe);
  if (GST_EVENT_TYPE(event) != GST_EVENT_SEGMENT) return GST_PAD_PROBE_OK;
  GstSegment segment;
  gst_segment_init(&segment, GST_FORMAT_TIME);
  segment.start = segment.time = segment.position =
      static_cast<Trailer*>(data)->start;
  GstEvent* other = gst_event_new_segment(&segment);
  gst_event_set_seqnum(other, gst_event_get_seqnum(event));
  gst_event_unref(event);
  GST_PAD_PROBE_INFO_DATA(probe) = other;
  return GST_PAD_PROBE_OK;
}

// Adds [parts] one after the other behind [pad].
bool chain(Trailer* trailer, GstPad* pad, std::vector<GstElement*> parts) {
  if (trailer->file) {
    // Pictures and sound come from one place, so neither may block the other.
    GstElement* queue = make(trailer->folder, "coreelements", "queue");
    if (queue == nullptr) return false;
    g_object_set(queue, "max-size-buffers", 0, "max-size-bytes", 0,
                 "max-size-time", static_cast<guint64>(1500 * GST_MSECOND), nullptr);
    parts.insert(parts.begin(), queue);
  }
  for (GstElement* part : parts) gst_bin_add(GST_BIN(trailer->pipeline), part);
  for (size_t i = 1; i < parts.size(); ++i) {
    if (!gst_element_link(parts[i - 1], parts[i])) return false;
  }
  for (size_t i = parts.size(); i-- > 0;) {
    gst_element_sync_state_with_parent(parts[i]);
  }
  GstPad* first = gst_element_get_static_pad(parts.front(), "sink");
  const bool linked = gst_pad_link(pad, first) == GST_PAD_LINK_OK;
  gst_object_unref(first);
  return linked;
}

void drop(GstElement* element) {
  if (element == nullptr) return;
  gst_element_set_state(element, GST_STATE_NULL);
  gst_object_unref(gst_object_ref_sink(element));
}

void add_video(Trailer* trailer, GstPad* pad, const char* kind) {
  GstElement *decoder = nullptr, *parser = nullptr;
  // The faster one first.
  for (const Recorded& one : kRecorded) {
    if (std::strcmp(one.media, kind) != 0) continue;
    decoder = make(trailer->folder, one.plugin, one.element);
    if (decoder == nullptr) continue;
    parser = make(trailer->folder, "videoparsersbad", one.parser);
    break;
  }
  GstElement* filter = make(trailer->folder, "coreelements", "capsfilter");
  GstElement* sink = make(trailer->folder, "coreelements", "fakesink");
  if (!decoder || !parser || !filter || !sink) _exit(1);
  if (g_object_class_find_property(G_OBJECT_GET_CLASS(decoder), "max-threads")) {
    // More threads keep more pictures. A recording can be much larger.
    gst_util_set_object_arg(G_OBJECT(decoder), "max-threads",
                            trailer->file ? "4" : "2");
  }
  if (g_object_class_find_property(G_OBJECT_GET_CLASS(decoder), "n-threads")) {
    gst_util_set_object_arg(G_OBJECT(decoder), "n-threads", "4");
  }
  GstCaps* formats =
      gst_caps_from_string("video/x-raw, format=(string){ I420, YV12, NV12 }");
  g_object_set(filter, "caps", formats, nullptr);
  gst_caps_unref(formats);
  // One that is late is left out, so that the sound stays with the pictures.
  g_object_set(sink, "sync", TRUE, "enable-last-sample", FALSE, "qos", TRUE,
               "max-lateness", static_cast<gint64>(60 * GST_MSECOND),
               "signal-handoffs", TRUE, nullptr);
  g_signal_connect(sink, "handoff", G_CALLBACK(on_due), trailer);
  g_signal_connect(sink, "preroll-handoff", G_CALLBACK(on_due), trailer);
  GstPad* end = gst_element_get_static_pad(sink, "sink");
  gst_pad_add_probe(end, GST_PAD_PROBE_TYPE_EVENT_DOWNSTREAM, on_new_size, trailer,
                    nullptr);
  gst_pad_add_probe(
      end,
      static_cast<GstPadProbeType>(GST_PAD_PROBE_TYPE_QUERY_DOWNSTREAM |
                                   GST_PAD_PROBE_TYPE_PUSH),
      on_query, nullptr, nullptr);
  gst_object_unref(end);
  if (!chain(trailer, pad, {parser, decoder, filter, sink})) _exit(1);
}

void add_audio(Trailer* trailer, GstPad* pad, bool opus) {
  GstElement *decoder = nullptr, *sink = nullptr;
  for (const auto& [plugin, name] :
       {std::pair("opus", "opusdec"), std::pair("fdkaac", "fdkaacdec"),
        std::pair("libav", "avdec_aac"), std::pair("faad", "faad")}) {
    if (opus != (std::strcmp(plugin, "opus") == 0)) continue;
    decoder = make(trailer->folder, plugin, name);
    if (decoder != nullptr) break;
  }
  if (decoder != nullptr) {
    for (const auto& [plugin, name] :
         {std::pair("pulseaudio", "pulsesink"), std::pair("pipewire", "pipewiresink"),
          std::pair("alsa", "alsasink")}) {
      sink = make(trailer->folder, plugin, name);
      if (sink == nullptr) continue;
      // Only this tells whether something listens.
      if (gst_element_set_state(sink, GST_STATE_READY) != GST_STATE_CHANGE_FAILURE) {
        break;
      }
      drop(sink);
      sink = nullptr;
    }
  }
  GstElement* convert = make(trailer->folder, "audioconvert", "audioconvert");
  GstElement* resample = make(trailer->folder, "audioresample", "audioresample");
  GstElement* volume = make(trailer->folder, "volume", "volume");
  if (decoder && sink && convert && resample && volume) {
    g_object_set(volume, "volume", trailer->loud, nullptr);
    trailer->volume = volume;
    if (!chain(trailer, pad, {decoder, convert, resample, volume, sink})) _exit(1);
    trailer->heard = true;
    return;
  }
  for (GstElement* part : {decoder, sink, convert, resample, volume}) drop(part);
  tell(trailer, 'Q', 0);
  GstElement* nowhere = make(trailer->folder, "coreelements", "fakesink");
  if (nowhere == nullptr) _exit(1);
  g_object_set(nowhere, "sync", TRUE, nullptr);
  if (!chain(trailer, pad, {nowhere})) _exit(1);
  trailer->heard = true;
}

void on_pad(GstElement*, GstPad* pad, gpointer data) {
  auto* trailer = static_cast<Trailer*>(data);
  GstCaps* caps = gst_pad_get_current_caps(pad);
  if (caps == nullptr && trailer->file) caps = gst_pad_query_caps(pad, nullptr);
  if (caps == nullptr || gst_caps_get_size(caps) == 0) return;
  const char* kind = gst_structure_get_name(gst_caps_get_structure(caps, 0));
  if (!trailer->file) {
    gst_pad_add_probe(pad, GST_PAD_PROBE_TYPE_EVENT_DOWNSTREAM, on_segment, trailer,
                      nullptr);
  }
  // From the internet it is always the same kind.
  if (std::strcmp(kind, "video/x-h264") == 0 ||
      (trailer->file && g_str_has_prefix(kind, "video/"))) {
    // Only the first one of a file.
    if (!trailer->file || trailer->video == nullptr) {
      if (trailer->file) trailer->video = GST_ELEMENT(trailer->pipeline);
      add_video(trailer, pad, kind);
    }
  } else if (std::strcmp(kind, "audio/mpeg") == 0 ||
             (trailer->file && std::strcmp(kind, "audio/x-opus") == 0)) {
    if (!trailer->file || !trailer->heard) {
      add_audio(trailer, pad, std::strcmp(kind, "audio/x-opus") == 0);
    }
  }
  gst_caps_unref(caps);
}

void on_all_pads(GstElement*, gpointer data) {
  static_cast<Trailer*>(data)->known = true;
}

GstElement* add_source(Trailer* trailer) {
  GstElement* source = make(trailer->folder, "app", "appsrc");
  GstElement* demuxer = make(trailer->folder, "isomp4", "qtdemux");
  if (source == nullptr || demuxer == nullptr) return nullptr;
  // It never has more than was asked for.
  g_object_set(source, "max-bytes", guint64{0}, "format", GST_FORMAT_BYTES,
               nullptr);
  gst_bin_add_many(GST_BIN(trailer->pipeline), source, demuxer, nullptr);
  if (!gst_element_link(source, demuxer)) return nullptr;
  g_signal_connect(demuxer, "pad-added", G_CALLBACK(on_pad), trailer);
  return source;
}

void end_of(GstElement* source) {
  GstFlowReturn result;
  g_signal_emit_by_name(source, "end-of-stream", &result);
}

}  // namespace

// The ear hears it that way.
static double loudness(int percent) {
  const double part = std::clamp(percent, 0, 100) / 100.0;
  return part * part * part;
}

static void set_up(Trailer& trailer, int width, int height, int volume) {
  trailer.picture.width = width;
  trailer.picture.height = height;
  trailer.picture.y.resize(width);
  trailer.picture.u.resize(width);
  trailer.picture.v.resize(width);
  trailer.picture.out.resize(static_cast<size_t>(width) * height * 4);
  trailer.loud = loudness(volume);
  trailer.folder = plugin_folder();
  if (!start_gstreamer(trailer.folder)) _exit(1);
  // A picture at once instead of in twenty steps.
  fcntl(STDOUT_FILENO, F_SETPIPE_SZ, 1 << 20);
  trailer.pipeline = gst_pipeline_new(nullptr);
}

int play_trailer(int width, int height, int start, int volume) {
  static Trailer trailer;
  set_up(trailer, width, height, volume);
  start = std::max(start, 0);
  trailer.start = start * GST_MSECOND;
  trailer.video = add_source(&trailer);
  if (trailer.video == nullptr) return 1;

  GstBus* bus = gst_element_get_bus(trailer.pipeline);
  int until = start;
  bool asked = true, ended = false, paused = false, starved = false;
  bool running = false, ready = false;
  const auto set_state = [&] {
    gst_element_set_state(trailer.pipeline, paused || starved || !ready
                                                ? GST_STATE_PAUSED
                                                : GST_STATE_PLAYING);
  };
  tell(&trailer, 'N', 0);
  for (;;) {
    pollfd input{STDIN_FILENO, POLLIN, 0};
    if (poll(&input, 1, ready ? 40 : 5) > 0) {
      uint32_t message[2];
      if (!read_all(message, sizeof(message))) return 0;
      const auto [what, value] = message;
      if (what == 'V' || what == 'A') {
        if (value > kMostBytes) return 1;
        GstBuffer* buffer = gst_buffer_new_allocate(nullptr, value, nullptr);
        GstMapInfo map;
        if (buffer == nullptr || !gst_buffer_map(buffer, &map, GST_MAP_WRITE)) return 1;
        const bool all = read_all(map.data, map.size);
        gst_buffer_unmap(buffer, &map);
        if (!all) return 0;
        // Only now it is known that there is sound.
        if (what == 'A' && trailer.audio == nullptr) {
          trailer.audio = running ? nullptr : add_source(&trailer);
          if (trailer.audio == nullptr) return 1;
        }
        GstFlowReturn result;
        g_signal_emit_by_name(what == 'V' ? trailer.video : trailer.audio,
                              "push-buffer", buffer, &result);
        gst_buffer_unref(buffer);
      } else if (what == 'T') {
        until = static_cast<int>(value);
        asked = false;
        if (!running) set_state();
        running = true;
      } else if (what == 'X') {
        ended = true;
        end_of(trailer.video);
        if (trailer.audio != nullptr) end_of(trailer.audio);
      } else if (what == 'S') {
        paused = value != 0;
        if (running) set_state();
      } else if (what == 'L') {
        trailer.loud = loudness(value);
        if (trailer.volume != nullptr) {
          g_object_set(trailer.volume, "volume", trailer.loud, nullptr);
        }
      }
    }
    // Going on before both have something to play would leave them out of step.
    if (running && !ready && trailer.shown >= 0 &&
        (trailer.audio == nullptr || trailer.heard) &&
        gst_element_get_state(trailer.pipeline, nullptr, nullptr, 0) ==
            GST_STATE_CHANGE_SUCCESS) {
      ready = true;
      set_state();
    }
    const int shown = trailer.shown;
    const int left = until - std::max(shown, start);
    if (!asked && !ended && left < kAhead) {
      asked = true;
      tell(&trailer, 'N', 0);
    }
    const bool dry = starved ? !ended && left < kEnough
                             : !ended && shown >= 0 && left < kTooLittle;
    if (dry != starved) {
      starved = dry;
      set_state();
      tell(&trailer, 'B', starved);
    }
    GstMessage* message = gst_bus_pop_filtered(
        bus, static_cast<GstMessageType>(GST_MESSAGE_ERROR | GST_MESSAGE_EOS));
    if (message == nullptr) continue;
    const bool over = GST_MESSAGE_TYPE(message) == GST_MESSAGE_EOS;
    gst_message_unref(message);
    if (!over || trailer.shown < 0) return 1;
    tell(&trailer, 'E', 0);
    return 0;
  }
}

// Where the first piece begins that is played from [start] on, in seconds, or
// less than nothing when there is none. Those pieces are added to [source].
static double add_pieces(GstElement* source, const std::string& folder, int start) {
  std::ifstream index(folder + "/index");
  double first = -1;
  for (std::string line; std::getline(index, line);) {
    std::istringstream words(line);
    words.imbue(std::locale::classic());
    std::string kind, name;
    double from = 0, to = 0;
    if (!(words >> kind >> name >> from >> to) || kind != "piece" ||
        name.find('/') != std::string::npos || to * 1000 <= start || to <= from) {
      continue;
    }
    const std::string path = folder + "/" + name;
    if (access(path.c_str(), R_OK) != 0) continue;
    if (first < 0) first = from;
    // With the times it does not have to read every file before it starts.
    gboolean added = FALSE;
    g_signal_emit_by_name(source, "add-fragment", path.c_str(),
                          static_cast<GstClockTime>((from - first) * GST_SECOND),
                          static_cast<GstClockTime>((to - from) * GST_SECOND),
                          &added);
  }
  return first;
}

int play_file(int width, int height, int start, int volume, const char* path) {
  static Trailer trailer;
  trailer.file = true;
  trailer.picture.most = kMostRecorded;
  trailer.there = false;
  set_up(trailer, width, height, volume);
  start = std::max(start, 0);
  GstBin* bin = GST_BIN(trailer.pipeline);
  if (g_file_test(path, G_FILE_TEST_IS_DIR)) {
    // It looks for these by itself, but only among what is loaded.
    for (const char* plugin : {"matroska", "typefindfunctions", "coreelements"}) {
      drop(make(trailer.folder, plugin, "none"));
    }
    GstElement* source = make(trailer.folder, "multifile", "splitmuxsrc");
    if (source == nullptr) return 1;
    g_object_set(source, "num-open-fragments", 4, nullptr);
    const double first = add_pieces(source, path, start);
    if (first < 0) return 1;
    trailer.base = static_cast<int>(first * 1000);
    g_signal_connect(source, "pad-added", G_CALLBACK(on_pad), &trailer);
    gst_bin_add(bin, source);
  } else {
    GstElement* source = make(trailer.folder, "coreelements", "filesrc");
    GstElement* demuxer = make(trailer.folder, "isomp4", "qtdemux");
    if (source == nullptr || demuxer == nullptr) return 1;
    g_object_set(source, "location", path, nullptr);
    gst_bin_add_many(bin, source, demuxer, nullptr);
    if (!gst_element_link(source, demuxer)) return 1;
    g_signal_connect(demuxer, "pad-added", G_CALLBACK(on_pad), &trailer);
    g_signal_connect(demuxer, "no-more-pads", G_CALLBACK(on_all_pads), &trailer);
  }
  GstBus* bus = gst_element_get_bus(trailer.pipeline);
  gst_element_set_state(trailer.pipeline, GST_STATE_PAUSED);
  // Without its streams a pipeline believes to be ready at once.
  for (int waited = 0; !trailer.known; waited += 10) {
    GstMessage* error = gst_bus_timed_pop_filtered(bus, 10 * GST_MSECOND,
                                                   GST_MESSAGE_ERROR);
    if (error != nullptr || waited > 20000) return 1;
  }
  if (trailer.video == nullptr ||
      gst_element_get_state(trailer.pipeline, nullptr, nullptr, 20 * GST_SECOND) !=
          GST_STATE_CHANGE_SUCCESS) {
    return 1;
  }
  trailer.last = GST_CLOCK_TIME_NONE;
  trailer.there = true;
  const auto flags =
      static_cast<GstSeekFlags>(GST_SEEK_FLAG_FLUSH | GST_SEEK_FLAG_ACCURATE);
  gst_element_seek_simple(trailer.pipeline, GST_FORMAT_TIME, flags,
                          std::max(start - std::max(trailer.base, 0), 0) * GST_MSECOND);
  gst_element_set_state(trailer.pipeline, GST_STATE_PLAYING);
  for (;;) {
    pollfd input{STDIN_FILENO, POLLIN, 0};
    if (poll(&input, 1, 40) > 0) {
      uint32_t message[2];
      if (!read_all(message, sizeof(message))) return 0;
      const auto [what, value] = message;
      if (what == 'S') {
        gst_element_set_state(trailer.pipeline,
                              value != 0 ? GST_STATE_PAUSED : GST_STATE_PLAYING);
      } else if (what == 'L') {
        trailer.loud = loudness(value);
        if (trailer.volume != nullptr) {
          g_object_set(trailer.volume, "volume", trailer.loud, nullptr);
        }
      }
    }
    GstMessage* message = gst_bus_pop_filtered(
        bus, static_cast<GstMessageType>(GST_MESSAGE_ERROR | GST_MESSAGE_EOS));
    if (message == nullptr) continue;
    const bool over = GST_MESSAGE_TYPE(message) == GST_MESSAGE_EOS;
    gst_message_unref(message);
    if (!over || trailer.shown < 0) return 1;
    tell(&trailer, 'E', 0);
    return 0;
  }
}
