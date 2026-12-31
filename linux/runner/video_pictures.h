// What both ways to play a video share: loading only the parts of GStreamer that
// are needed, and turning what a decoder makes into pictures of another size.
#ifndef TINTCADE_VIDEO_PICTURES_H_
#define TINTCADE_VIDEO_PICTURES_H_

#include <dlfcn.h>
#include <gst/gst.h>
#include <gst/video/video.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <string>
#include <vector>

// Plays what comes in on standard input, see trailer.cc.
int play_trailer(int width, int height, int start, int volume);
// The same for a clip or a recording of the user.
int play_file(int width, int height, int start, int volume, const char* path);

namespace {

// Anything larger would take far more memory than a background is worth.
constexpr int kMaxPixels = 2560 * 1440;
constexpr int kMaxSide = 4096;

// Which samples make up each one of the output, and how much of each, in 1/256.
struct Reach {
  int taps = 0;  // The same for all of them, some count for nothing.
  std::vector<int> first;
  std::vector<uint16_t> parts;
};

// Shrinks [from, from + length) of a line with [limit] samples to [count].
Reach reach_of(double from, double length, int limit, int count) {
  Reach out;
  const double step = length / count;
  out.taps = static_cast<int>(std::ceil(step)) + 1;
  out.first.resize(count);
  out.parts.assign(static_cast<size_t>(count) * out.taps, 0);
  for (int i = 0; i < count; ++i) {
    const double start = std::clamp(from + i * step, 0.0, limit - 1.0);
    const double end = std::min<double>(start + step, limit);
    const int first = static_cast<int>(start);
    const int last = std::min(static_cast<int>(std::ceil(end)), first + out.taps) - 1;
    out.first[i] = first;
    int left = 256;
    for (int at = first; at <= last; ++at) {
      const double part = std::min<double>(end, at + 1) - std::max<double>(start, at);
      const int share =
          at == last ? left
                     : std::min<int>(left, std::lround(part / (end - start) * 256));
      out.parts[static_cast<size_t>(i) * out.taps + at - first] = share;
      left -= share;
    }
  }
  return out;
}

struct Plane {
  Reach columns, rows;
  std::vector<uint16_t> line;  // One row of the source, already shrunk in height.

  void resize(double x, double y, double width, double height, int full_width,
              int full_height, int out_width, int out_height) {
    columns = reach_of(x, width, full_width, out_width);
    rows = reach_of(y, height, full_height, out_height);
    line.assign(full_width + columns.taps, 0);
  }

  // [step] is 2 where two colours take turns.
  void read(const uint8_t* data, int stride, int step, int row, uint8_t* out) {
    const int from = columns.first.front();
    const int to = std::min<int>(columns.first.back() + columns.taps,
                                 line.size() - columns.taps);
    uint16_t* sum = line.data();
    std::fill(sum + from, sum + to, 0);
    for (int tap = 0; tap < rows.taps; ++tap) {
      const uint16_t part = rows.parts[static_cast<size_t>(row) * rows.taps + tap];
      if (part == 0) continue;
      const uint8_t* source =
          data + static_cast<ptrdiff_t>(rows.first[row] + tap) * stride;
      if (step == 1) {
        for (int x = from; x < to; ++x) sum[x] += source[x] * part;
      } else {
        for (int x = from; x < to; ++x) sum[x] += source[x * 2] * part;
      }
    }
    const uint16_t* part = columns.parts.data();
    const int count = columns.first.size(), taps = columns.taps;
    for (int x = 0; x < count; ++x, part += taps) {
      const uint16_t* at = sum + columns.first[x];
      uint32_t all = 0;
      for (int tap = 0; tap < taps; ++tap) all += at[tap] * uint32_t{part[tap]};
      out[x] = all >> 16;
    }
  }
};

struct Player {
  int width = 0, height = 0, fps = 0;
  int most = kMaxPixels;
  bool still = false;  // Only the first picture.
  GstElement* pipeline = nullptr;
  GstElement* decoder = nullptr;
  GstVideoInfo info;
  bool known = false;
  guint64 next = 0;  // The picture to write, counted from the start.
  bool wrote = false;
  Plane luma, chroma;
  std::vector<uint8_t> y, u, v, out;
  int red_v = 0, green_u = 0, green_v = 0, blue_u = 0, gain = 0, black = 0;
};

bool write_all(const std::vector<uint8_t>& bytes) {
  for (size_t at = 0; at < bytes.size();) {
    const ssize_t count = write(STDOUT_FILENO, bytes.data() + at, bytes.size() - at);
    if (count > 0) {
      at += count;
    } else if (errno != EINTR) {
      return false;
    }
  }
  return true;
}

bool prepare(Player* player, const GstCaps* caps) {
  if (!gst_video_info_from_caps(&player->info, caps)) return false;
  const int width = GST_VIDEO_INFO_WIDTH(&player->info);
  const int height = GST_VIDEO_INFO_HEIGHT(&player->info);
  if (width < 2 || height < 2 || width > player->most / height) return false;
  // The part in the middle that has the shape of the output.
  const double scale = std::max(player->width / double(width),
                                player->height / double(height));
  const double w = player->width / scale, h = player->height / scale;
  const double x = (width - w) / 2, y = (height - h) / 2;
  player->luma.resize(x, y, w, h, width, height, player->width, player->height);
  player->chroma.resize(x / 2, y / 2, w / 2, h / 2, (width + 1) / 2,
                        (height + 1) / 2, player->width, player->height);
  const GstVideoColorimetry& color = player->info.colorimetry;
  double kr = 0.2126, kb = 0.0722;
  if (color.matrix == GST_VIDEO_COLOR_MATRIX_BT601 ||
      (color.matrix == GST_VIDEO_COLOR_MATRIX_UNKNOWN && height < 720)) {
    kr = 0.299;
    kb = 0.114;
  }
  const bool full = color.range == GST_VIDEO_COLOR_RANGE_0_255;
  const double unit = 65536, wide = full ? 1 : 255.0 / 224, kg = 1 - kr - kb;
  player->black = full ? 0 : 16;
  player->gain = std::lround(unit * (full ? 1 : 255.0 / 219));
  player->red_v = std::lround(unit * wide * 2 * (1 - kr));
  player->blue_u = std::lround(unit * wide * 2 * (1 - kb));
  player->green_u = std::lround(unit * wide * 2 * (1 - kb) * kb / kg);
  player->green_v = std::lround(unit * wide * 2 * (1 - kr) * kr / kg);
  player->known = true;
  return true;
}

void convert(Player* player, const GstVideoFrame& frame) {
  const GstVideoFormat format = GST_VIDEO_FRAME_FORMAT(&frame);
  const bool paired = format == GST_VIDEO_FORMAT_NV12;
  const auto* y = static_cast<const uint8_t*>(GST_VIDEO_FRAME_COMP_DATA(&frame, 0));
  const auto* u = static_cast<const uint8_t*>(GST_VIDEO_FRAME_COMP_DATA(&frame, 1));
  const auto* v = static_cast<const uint8_t*>(GST_VIDEO_FRAME_COMP_DATA(&frame, 2));
  const auto clamp = [](int value) {
    return static_cast<uint8_t>(std::clamp(value >> 16, 0, 255));
  };
  uint8_t* out = player->out.data();
  for (int row = 0; row < player->height; ++row) {
    player->luma.read(y, GST_VIDEO_FRAME_COMP_STRIDE(&frame, 0), 1, row,
                      player->y.data());
    player->chroma.read(u, GST_VIDEO_FRAME_COMP_STRIDE(&frame, 1), paired ? 2 : 1,
                        row, player->u.data());
    player->chroma.read(v, GST_VIDEO_FRAME_COMP_STRIDE(&frame, 2), paired ? 2 : 1,
                        row, player->v.data());
    for (int x = 0; x < player->width; ++x, out += 4) {
      const int light = (player->y[x] - player->black) * player->gain + 32768;
      const int cb = player->u[x] - 128, cr = player->v[x] - 128;
      out[0] = clamp(light + cb * player->blue_u);
      out[1] = clamp(light - cb * player->green_u - cr * player->green_v);
      out[2] = clamp(light + cr * player->red_v);
      out[3] = 255;
    }
  }
}

// Lets the decoder hand over its own pictures instead of copies.
GstPadProbeReturn on_query(GstPad*, GstPadProbeInfo* probe, gpointer) {
  GstQuery* query = GST_PAD_PROBE_INFO_QUERY(probe);
  if (GST_QUERY_TYPE(query) != GST_QUERY_ALLOCATION) return GST_PAD_PROBE_OK;
  gst_query_add_allocation_meta(query, GST_VIDEO_META_API_TYPE, nullptr);
  return GST_PAD_PROBE_HANDLED;
}

// Where the plugins are, when that is the usual place next to the library.
std::string plugin_folder() {
  Dl_info library;
  if (dladdr(reinterpret_cast<void*>(gst_init), &library) == 0) return "";
  const std::string path = library.dli_fname;
  const size_t slash = path.rfind('/');
  if (slash == std::string::npos) return "";
  const std::string folder = path.substr(0, slash) + "/gstreamer-1.0/";
  return access((folder + "libgstcoreelements.so").c_str(), R_OK) == 0 ? folder
                                                                        : "";
}

// The list of everything GStreamer can do takes more memory than playing a
// video, so only what is needed gets loaded.
GstElement* make(const std::string& folder, const char* plugin,
                 const char* element) {
  if (!folder.empty()) {
    GstPlugin* loaded = gst_plugin_load_file(
        (folder + "libgst" + plugin + ".so").c_str(), nullptr);
    if (loaded != nullptr) gst_object_unref(loaded);
  }
  return gst_element_factory_make(element, nullptr);
}

struct Decoder {
  const char* media;
  const char* plugin;
  const char* element;
  const char* parser;  // From videoparsersbad.
};
constexpr Decoder kDecoders[] = {
    {"video/x-vp9", "vpx", "vp9dec", nullptr},
    {"video/x-vp8", "vpx", "vp8dec", nullptr},
    {"video/x-h264", "openh264", "openh264dec", "h264parse"},
    {"video/x-vp9", "libav", "avdec_vp9", nullptr},
    {"video/x-vp8", "libav", "avdec_vp8", nullptr},
    {"video/x-h264", "libav", "avdec_h264", nullptr},
};

// What the user's own recordings can be, the faster one first.
struct Recorded {
  const char* media;
  const char* plugin;
  const char* element;
  const char* parser;
};
constexpr Recorded kRecorded[] = {
    {"video/x-h264", "libav", "avdec_h264", "h264parse"},
    {"video/x-h264", "openh264", "openh264dec", "h264parse"},
    {"video/x-h265", "libav", "avdec_h265", "h265parse"},
    {"video/x-h265", "de265", "libde265dec", "h265parse"},
    {"video/x-av1", "dav1d", "dav1ddec", "av1parse"},
    {"video/x-av1", "aom", "av1dec", "av1parse"},
};
// An 8K screen.
constexpr int kMostRecorded = 7680 * 4320;

// Keeps GStreamer from reading or writing the list of everything it can do.
bool start_gstreamer(const std::string& folder) {
  if (!folder.empty()) {
    g_setenv("GST_REGISTRY_DISABLE", "yes", TRUE);
    g_setenv("GST_REGISTRY_UPDATE", "no", TRUE);
    for (const char* name : {"GST_PLUGIN_PATH", "GST_PLUGIN_PATH_1_0",
                             "GST_PLUGIN_SYSTEM_PATH", "GST_PLUGIN_SYSTEM_PATH_1_0"}) {
      g_setenv(name, "", TRUE);
    }
  }
  return gst_init_check(nullptr, nullptr, nullptr);
}

}  // namespace

#endif  // TINTCADE_VIDEO_PICTURES_H_
