// Plays a short silent video for whoever starts it: a program of its own, so
// that everything a decoder needs is gone from memory when the video is.
//
//   tintcade-video FILE WIDTH HEIGHT FPS
//
// FILE is a WebM (VP8, VP9) or MP4 (H.264) on this computer. Standard output
// gets nothing but pictures, one after the other: each is WIDTH * HEIGHT * 4
// bytes, rows from the top without gaps, every pixel as blue, green, red and
// 255. The video fills that size, what sticks out is cut off, and it starts
// over at its end, forever.
//
// Nothing is timed here: reading FPS pictures a second plays it at the right
// speed, reading none pauses it. To stop it, close the pipe or kill it.
//
//   tintcade-video --trailer WIDTH HEIGHT START VOLUME
//
// plays a video with sound that is sent to it piece by piece, see trailer.cc.
// The same file plays the user's own with --file.
//
//   tintcade-video --still FILE WIDTH HEIGHT
//
// writes the first picture of a clip or of a piece of a recording, and exits.
//
// It exits with 1 when it cannot play the file and with 2 when it was started
// the wrong way. A reader that got no picture until then keeps its still one.

#include "video_pictures.h"

#include <malloc.h>
#include <sys/prctl.h>
#include <sys/resource.h>

#include <csignal>
#include <cstdio>
#include <cstring>
#include <initializer_list>

namespace {

// Every decoded picture comes by here, on the only thread that has work. As
// long as writing waits for the reader, nothing more is decoded.
GstPadProbeReturn on_picture(GstPad* pad, GstPadProbeInfo* probe, gpointer data) {
  auto* player = static_cast<Player*>(data);
  GstBuffer* buffer = GST_PAD_PROBE_INFO_BUFFER(probe);
  if (!player->known) {
    GstCaps* caps = gst_pad_get_current_caps(pad);
    const bool fine = caps != nullptr && prepare(player, caps);
    if (caps != nullptr) gst_caps_unref(caps);
    if (!fine) _exit(1);
  }
  GstClockTime end = GST_BUFFER_PTS(buffer);
  if (!GST_CLOCK_TIME_IS_VALID(end)) return GST_PAD_PROBE_OK;
  if (GST_BUFFER_DURATION_IS_VALID(buffer)) {
    end += GST_BUFFER_DURATION(buffer);
  } else {
    const int n = GST_VIDEO_INFO_FPS_N(&player->info);
    const int d = GST_VIDEO_INFO_FPS_D(&player->info);
    end += n > 0 ? gst_util_uint64_scale(GST_SECOND, d, n) : GST_SECOND / 30;
  }
  bool converted = false;
  // A slower video shows pictures more than once, a faster one skips some.
  while (gst_util_uint64_scale(player->next, GST_SECOND, player->fps) < end) {
    if (!converted) {
      GstVideoFrame frame;
      if (!gst_video_frame_map(&frame, &player->info, buffer, GST_MAP_READ)) {
        _exit(1);
      }
      convert(player, frame);
      gst_video_frame_unmap(&frame);
      converted = true;
    }
    // The reader has gone, so there is nothing left to do.
    if (!write_all(player->out) || player->still) _exit(0);
    player->wrote = true;
    ++player->next;
  }
  return GST_PAD_PROBE_OK;
}

// A different size in the middle of the video.
GstPadProbeReturn on_event(GstPad*, GstPadProbeInfo* probe, gpointer data) {
  if (GST_EVENT_TYPE(GST_PAD_PROBE_INFO_EVENT(probe)) == GST_EVENT_CAPS) {
    static_cast<Player*>(data)->known = false;
  }
  return GST_PAD_PROBE_OK;
}

struct Setup {
  Player* player;
  std::string folder;
};

void on_stream(GstElement*, GstPad* pad, gpointer data) {
  auto* setup = static_cast<Setup*>(data);
  Player* player = setup->player;
  GstCaps* caps = gst_pad_get_current_caps(pad);
  if (caps == nullptr) return;
  const GstStructure* kind = gst_caps_get_structure(caps, 0);
  int width = 0, height = 0;
  gst_structure_get_int(kind, "width", &width);
  gst_structure_get_int(kind, "height", &height);
  const bool small = width > 0 && height > 0 && width <= player->most / height;
  std::vector<Decoder> decoders;
  if (player->still) {
    for (const Recorded& one : kRecorded) {
      decoders.push_back({one.media, one.plugin, one.element, one.parser});
    }
  } else {
    decoders.assign(std::begin(kDecoders), std::end(kDecoders));
  }
  for (const Decoder& decoder : decoders) {
    if (player->decoder != nullptr || !small ||
        !gst_structure_has_name(kind, decoder.media)) {
      continue;
    }
    GstElement* element = make(setup->folder, decoder.plugin, decoder.element);
    if (element == nullptr) continue;
    GstElement* first = element;
    if (decoder.parser != nullptr) {
      first = make(setup->folder, "videoparsersbad", decoder.parser);
      if (first == nullptr) {
        gst_object_unref(element);
        continue;
      }
    }
    player->decoder = element;
    // Every further thread keeps pictures of its own.
    for (const char* name : {"threads", "max-threads", "n-threads"}) {
      if (g_object_class_find_property(G_OBJECT_GET_CLASS(element), name)) {
        gst_util_set_object_arg(G_OBJECT(element), name, "1");
      }
    }
    GstElement* filter = make(setup->folder, "coreelements", "capsfilter");
    GstElement* sink = make(setup->folder, "coreelements", "fakesink");
    if (filter == nullptr || sink == nullptr) _exit(1);
    GstCaps* formats =
        gst_caps_from_string("video/x-raw, format=(string){ I420, YV12, NV12 }");
    g_object_set(filter, "caps", formats, nullptr);
    gst_caps_unref(formats);
    g_object_set(sink, "sync", FALSE, "enable-last-sample", FALSE, nullptr);
    GstPad* end = gst_element_get_static_pad(sink, "sink");
    gst_pad_add_probe(end, GST_PAD_PROBE_TYPE_BUFFER, on_picture, player, nullptr);
    gst_pad_add_probe(end, GST_PAD_PROBE_TYPE_EVENT_DOWNSTREAM, on_event, player,
                      nullptr);
    gst_pad_add_probe(
        end,
        static_cast<GstPadProbeType>(GST_PAD_PROBE_TYPE_QUERY_DOWNSTREAM |
                                     GST_PAD_PROBE_TYPE_PUSH),
        on_query, nullptr, nullptr);
    gst_object_unref(end);
    GstBin* bin = GST_BIN(player->pipeline);
    if (first != element) gst_bin_add(bin, first);
    gst_bin_add_many(bin, element, filter, sink, nullptr);
    bool linked = first == element || gst_element_link(first, element);
    linked = linked && gst_element_link_many(element, filter, sink, nullptr);
    if (!linked) _exit(1);
    for (GstElement* each : {sink, filter, element, first}) {
      gst_element_sync_state_with_parent(each);
    }
    GstPad* start = gst_element_get_static_pad(first, "sink");
    if (gst_pad_link(pad, start) != GST_PAD_LINK_OK) _exit(1);
    gst_object_unref(start);
  }
  gst_caps_unref(caps);
}

const char* demuxer_of(const char* file) {
  unsigned char head[12] = {};
  FILE* in = std::fopen(file, "rb");
  if (in == nullptr) return nullptr;
  const size_t count = std::fread(head, 1, sizeof(head), in);
  std::fclose(in);
  if (count < sizeof(head)) return nullptr;
  if (std::memcmp(head, "\x1A\x45\xDF\xA3", 4) == 0) return "matroska";
  if (std::memcmp(head + 4, "ftyp", 4) == 0) return "isomp4";
  return nullptr;
}

int play(Player* player, const char* file) {
  const char* plugin = demuxer_of(file);
  if (plugin == nullptr) return 1;
  Setup setup{player, plugin_folder()};
  if (!start_gstreamer(setup.folder)) return 1;
  player->pipeline = gst_pipeline_new(nullptr);
  GstElement* source = make(setup.folder, "coreelements", "filesrc");
  GstElement* demuxer = make(
      setup.folder, plugin, plugin[0] == 'm' ? "matroskademux" : "qtdemux");
  if (source == nullptr || demuxer == nullptr) return 1;
  g_object_set(source, "location", file, nullptr);
  gst_bin_add_many(GST_BIN(player->pipeline), source, demuxer, nullptr);
  if (!gst_element_link(source, demuxer)) return 1;
  g_signal_connect(demuxer, "pad-added", G_CALLBACK(on_stream), &setup);
  // Only sound, or a kind of video nothing here can read.
  g_signal_connect(demuxer, "no-more-pads",
                   G_CALLBACK(+[](GstElement*, gpointer data) {
                     const Player* player = static_cast<Setup*>(data)->player;
                     if (player->decoder == nullptr) _exit(1);
                   }),
                   &setup);
  gst_element_set_state(player->pipeline, GST_STATE_PLAYING);
  GstBus* bus = gst_element_get_bus(player->pipeline);
  for (;;) {
    GstMessage* message = gst_bus_timed_pop_filtered(
        bus, GST_CLOCK_TIME_NONE,
        static_cast<GstMessageType>(GST_MESSAGE_ERROR | GST_MESSAGE_EOS));
    if (message == nullptr) continue;
    const bool ended = GST_MESSAGE_TYPE(message) == GST_MESSAGE_EOS;
    gst_message_unref(message);
    // Without a picture since the start it would go round for nothing.
    if (!ended || !player->wrote) return 1;
    player->next = 0;
    player->wrote = false;
    if (!gst_element_seek_simple(
            player->pipeline, GST_FORMAT_TIME,
            static_cast<GstSeekFlags>(GST_SEEK_FLAG_FLUSH | GST_SEEK_FLAG_KEY_UNIT),
            0)) {
      return 1;
    }
  }
}

int number(const char* text, int most) {
  char* end = nullptr;
  const long value = std::strtol(text, &end, 10);
  return *text != '\0' && *end == '\0' && value > 0 && value <= most ? value : 0;
}

}  // namespace

int main(int argc, char** argv) {
  Player player;
  const bool trailer = argc == 6 && std::strcmp(argv[1], "--trailer") == 0;
  const bool file = argc == 7 && std::strcmp(argv[1], "--file") == 0;
  player.still = argc == 5 && std::strcmp(argv[1], "--still") == 0;
  if (player.still) {
    player.width = number(argv[3], kMaxSide);
    player.height = number(argv[4], kMaxSide);
    player.fps = 1;
    player.most = kMostRecorded;
  } else if (trailer || file) {
    player.width = number(argv[2], kMaxSide);
    player.height = number(argv[3], kMaxSide);
    player.fps = 30;
  } else if (argc == 5) {
    player.width = number(argv[2], kMaxSide);
    player.height = number(argv[3], kMaxSide);
    player.fps = number(argv[4], 60);
  }
  if (player.width == 0 || player.height == 0 || player.fps == 0) {
    std::fputs("usage: tintcade-video FILE WIDTH HEIGHT FPS\n", stderr);
    return 2;
  }
  std::signal(SIGPIPE, SIG_IGN);
  // The file is from the internet: no more memory than a video could need, and
  // no way to more rights. The game goes first.
  // What the user recorded can be as large as the screen.
  const rlim_t most = file || player.still ? 2048u << 20 : 768u << 20;
  const rlimit memory{most, most};
  setrlimit(RLIMIT_AS, &memory);
  prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0);
  if (!trailer && !file) setpriority(PRIO_PROCESS, 0, 10);
#ifdef __GLIBC__
  // Pictures go back to the system as soon as they are free.
  mallopt(M_ARENA_MAX, 1);
  mallopt(M_MMAP_THRESHOLD, 128 * 1024);
#endif
  if (file) {
    _exit(play_file(player.width, player.height, std::atoi(argv[4]),
                    std::atoi(argv[5]), argv[6]));
  }
  if (trailer) {
    _exit(play_trailer(player.width, player.height, std::atoi(argv[4]),
                       std::atoi(argv[5])));
  }
  player.y.resize(player.width);
  player.u.resize(player.width);
  player.v.resize(player.width);
  player.out.resize(static_cast<size_t>(player.width) * player.height * 4);
  // Leaving at once: whatever is still decoding has nothing to save.
  _exit(play(&player, argv[player.still ? 2 : 1]));
}
