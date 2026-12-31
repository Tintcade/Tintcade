#include "overlay_animation.h"

#include <fcntl.h>
#include <gio/gunixinputstream.h>
#include <glib-unix.h>
#include <glib/gstdio.h>
#include <sys/mman.h>
#include <unistd.h>

#include <algorithm>
#include <array>
#include <cerrno>
#include <cmath>
#include <cstring>
#include <utility>

#include "overlay_widgets.h"

namespace {

// Everything in here comes from the internet. Larger pictures stand still.
constexpr int kMaxPixels = 1920 * 1200;
constexpr int kMaxSide = 8192;
// Broken frames in a row before it gives up.
constexpr int kMaxBroken = 16;
constexpr gsize kMaxVideoBytes = 24u * 1024u * 1024u;
// From here on a file is worth being on disk instead of in memory.
constexpr gsize kLargeFile = 128u * 1024u;
// A picture of a video fits into the pipe, so it arrives in one piece. Pipes
// cannot be larger without special rights.
constexpr int kPipeBytes = 1024 * 1024;

guint32 big32(const guint8* at) {
  return guint32{at[0]} << 24 | guint32{at[1]} << 16 | guint32{at[2]} << 8 | at[3];
}

int big16(const guint8* at) { return at[0] << 8 | at[1]; }

int little16(const guint8* at) { return at[1] << 8 | at[0]; }

bool is_chunk(const guint8* chunk, const char* kind) {
  return std::memcmp(chunk + 4, kind, 4) == 0;
}

guint32 crc32(const char* data, gsize size) {
  static const auto table = [] {
    std::array<guint32, 256> out{};
    for (guint32 i = 0; i < 256; ++i) {
      guint32 value = i;
      for (int bit = 0; bit < 8; ++bit) {
        value = value & 1 ? 0xEDB88320u ^ (value >> 1) : value >> 1;
      }
      out[i] = value;
    }
    return out;
  }();
  guint32 value = ~0u;
  for (gsize i = 0; i < size; ++i) {
    value = table[(value ^ static_cast<guint8>(data[i])) & 0xff] ^ (value >> 8);
  }
  return ~value;
}

void append32(std::string* out, guint32 value) {
  const guint32 big = GUINT32_TO_BE(value);
  out->append(reinterpret_cast<const char*>(&big), 4);
}

// Finishes the chunk whose length is at [start].
void close_chunk(std::string* png, gsize start) {
  const guint32 length = GUINT32_TO_BE(png->size() - start - 8);
  std::memcpy(&(*png)[start], &length, 4);
  append32(png, crc32(png->data() + start + 4, png->size() - start - 4));
}

// A file that is gone as soon as nobody has it open, however this ends. It is
// not in /tmp, which often is memory as well.
int hidden_file() {
  const char* folder = g_get_user_cache_dir();
  g_mkdir_with_parents(folder, 0700);
  gchar* path = g_build_filename(folder, "tintcade-XXXXXX", nullptr);
  const int file = g_mkstemp_full(path, O_RDWR | O_CLOEXEC, 0600);
  if (file >= 0) g_unlink(path);
  g_free(path);
  return file;
}

bool write_all(int file, const void* data, gsize size) {
  const auto* at = static_cast<const guint8*>(data);
  while (size > 0) {
    const ssize_t count = write(file, at, size);
    if (count > 0) {
      at += count;
      size -= count;
    } else if (count == 0 || errno != EINTR) {
      return false;
    }
  }
  return true;
}

// Null when it has to stay in memory.
GBytes* move_to_disk(GBytes* bytes) {
  gsize size = 0;
  const void* data = g_bytes_get_data(bytes, &size);
  if (size < kLargeFile) return nullptr;
  const int file = hidden_file();
  if (file < 0) return nullptr;
  GMappedFile* map = write_all(file, data, size)
                         ? g_mapped_file_new_from_fd(file, FALSE, nullptr)
                         : nullptr;
  close(file);
  if (map == nullptr) return nullptr;
  GBytes* out = g_mapped_file_get_bytes(map);
  g_mapped_file_unref(map);
  return out;
}

// Turns the pixels of a GIF back into numbers of colours. Returns how many there
// were, at most out->size().
gsize unpack_gif(const guint8* data, gsize at, gsize end, std::vector<guint8>* out) {
  if (at >= end) return 0;
  const int first_bits = data[at++];
  if (first_bits < 1 || first_bits > 8) return 0;
  constexpr int kCodes = 4096;
  guint16 before[kCodes];  // An entry is another one and a colour after it.
  guint16 length[kCodes];
  guint8 last[kCodes], first[kCodes];
  const int clear = 1 << first_bits;
  for (int i = 0; i < clear; ++i) {
    before[i] = 0;
    length[i] = 1;
    last[i] = first[i] = i;
  }
  int bits = first_bits + 1, codes = clear + 2, previous = -1;
  guint32 pending = 0;
  int have = 0;
  gsize done = 0;
  while (at < end && data[at] != 0) {
    gsize block = data[at++];
    block = std::min(block, end - at);
    for (const gsize stop = at + block; at < stop;) {
      pending |= guint32{data[at++]} << have;
      have += 8;
      while (have >= bits) {
        const int code = pending & ((1u << bits) - 1);
        pending >>= bits;
        have -= bits;
        if (code == clear) {
          bits = first_bits + 1;
          codes = clear + 2;
          previous = -1;
          continue;
        }
        if (code == clear + 1 || code > codes || (previous < 0 && code >= clear) ||
            (code == codes && codes >= kCodes)) {
          return done;
        }
        if (previous >= 0 && codes < kCodes) {
          before[codes] = previous;
          length[codes] = length[previous] + 1;
          first[codes] = first[previous];
          last[codes] = first[code == codes ? previous : code];
          ++codes;
          if (codes == 1 << bits && bits < 12) ++bits;
        }
        // Back to front, and what does not fit is dropped.
        const gsize size = length[code];
        for (gsize i = size, entry = code; i-- > 0; entry = before[entry]) {
          if (done + i < out->size()) (*out)[done + i] = last[entry];
        }
        done = std::min(done + size, out->size());
        if (done == out->size()) return done;
        previous = code;
      }
    }
  }
  return done;
}

// What [below] looks like under [pixel], both with their alpha multiplied in.
guint32 blend(guint32 pixel, guint32 below) {
  const guint32 left = 255 - (pixel >> 24);
  if (left == 0) return pixel;
  if (left == 255) return below;
  // Two channels at a time.
  guint32 rb = (below & 0xff00ff) * left + 0x800080;
  guint32 ag = ((below >> 8) & 0xff00ff) * left + 0x800080;
  rb = ((rb + ((rb >> 8) & 0xff00ff)) >> 8) & 0xff00ff;
  ag = (ag + ((ag >> 8) & 0xff00ff)) & 0xff00ff00;
  return pixel + (rb | ag);
}

}  // namespace

std::unique_ptr<Animation> Animation::open(GBytes* file, int width, int height) {
  std::unique_ptr<Animation> out(new Animation());
  out->data_ = static_cast<const guint8*>(g_bytes_get_data(file, &out->size_));
  if (out->data_ == nullptr || !(out->start_gif() || out->start_png())) {
    return nullptr;
  }
  if (out->width_ < 1 || out->height_ < 1 || out->width_ > kMaxSide ||
      out->height_ > kMaxSide || out->width_ > kMaxPixels / out->height_) {
    return nullptr;
  }
  // One frame is a picture like any other.
  out->at_ = out->start_;
  Frame frame;
  if (!out->next(&frame) || !out->next(&frame)) return nullptr;
  out->at_ = out->start_;

  int shrink = out->width_ / std::max(width, 1);
  if (height > 0) shrink = std::min(shrink, out->height_ / height);
  out->shrink_ = std::max(shrink, 1);
  out->surface_ = cairo_image_surface_create(
      CAIRO_FORMAT_ARGB32, (out->width_ + out->shrink_ - 1) / out->shrink_,
      (out->height_ + out->shrink_ - 1) / out->shrink_);
  if (cairo_surface_status(out->surface_) != CAIRO_STATUS_SUCCESS) return nullptr;
  out->file_ = move_to_disk(file);
  out->mapped_ = out->file_ != nullptr;
  // A copy, because what was downloaded has room for more than it holds.
  if (!out->mapped_) out->file_ = g_bytes_new(out->data_, out->size_);
  out->data_ = static_cast<const guint8*>(g_bytes_get_data(out->file_, nullptr));
  out->first_delay_ = out->advance();
  return out->shown_ > 0 ? std::move(out) : nullptr;
}

Animation::~Animation() {
  if (surface_ != nullptr) cairo_surface_destroy(surface_);
  if (file_ != nullptr) g_bytes_unref(file_);
}

gint64 Animation::advance() {
  for (int broken = 0; broken < kMaxBroken;) {
    Frame frame;
    if (!next(&frame)) {
      if (shown_ == 0 || plays_ == 1) return 0;
      if (plays_ > 1) --plays_;
      at_ = start_;
      shown_ = 0;
      clear();
      continue;
    }
    if (!draw(frame)) {
      ++broken;
      continue;
    }
    ++shown_;
    if (mapped_) {
      // It can be read again from the disk.
      madvise(const_cast<guint8*>(data_), size_, MADV_DONTNEED);
    }
    return frame.delay;
  }
  return 0;
}

bool Animation::draw(const Frame& frame) {
  return gif_ ? draw_gif(frame) : draw_png(frame);
}

// Does what the last frame wanted to happen after it, and remembers what this
// one will want.
void Animation::begin(const Frame& frame) {
  if (dispose_ == Dispose::clear) {
    paint(last_, false, [](int, int) { return 0u; });
  } else if (dispose_ == Dispose::previous) {
    copy_saved(last_, false);
    std::vector<guint32>().swap(saved_);
  }
  last_ = frame.area;
  dispose_ = frame.dispose;
  if (dispose_ == Dispose::previous) copy_saved(last_, true);
}

void Animation::clear() {
  cairo_surface_flush(surface_);
  std::memset(cairo_image_surface_get_data(surface_), 0,
              static_cast<gsize>(cairo_image_surface_get_stride(surface_)) *
                  cairo_image_surface_get_height(surface_));
  cairo_surface_mark_dirty(surface_);
  dispose_ = Dispose::keep;
  std::vector<guint32>().swap(saved_);
}

void Animation::copy_saved(const Area& area, bool save) {
  const int left = area.x / shrink_, top = area.y / shrink_;
  const int width = (area.x + area.width - 1) / shrink_ - left + 1;
  const int height = (area.y + area.height - 1) / shrink_ - top + 1;
  if (save) saved_.resize(static_cast<gsize>(width) * height);
  cairo_surface_flush(surface_);
  guint8* pixels = cairo_image_surface_get_data(surface_);
  const int stride = cairo_image_surface_get_stride(surface_);
  for (int y = 0; y < height; ++y) {
    guint8* line = pixels + static_cast<gsize>(top + y) * stride + left * 4;
    guint32* kept = saved_.data() + static_cast<gsize>(y) * width;
    save ? std::memcpy(kept, line, width * 4) : std::memcpy(line, kept, width * 4);
  }
  if (!save) cairo_surface_mark_dirty(surface_);
}

// Puts pixel(x, y) into a part of the picture. When it is kept smaller, every
// pixel is the average of a square.
template <class Pixel>
void Animation::paint(const Area& area, bool over, Pixel pixel) {
  cairo_surface_flush(surface_);
  guint8* pixels = cairo_image_surface_get_data(surface_);
  const int stride = cairo_image_surface_get_stride(surface_);
  const int right = area.x + area.width, bottom = area.y + area.height;
  if (shrink_ == 1) {
    for (int y = area.y; y < bottom; ++y) {
      auto* line = reinterpret_cast<guint32*>(pixels + static_cast<gsize>(y) * stride);
      for (int x = area.x; x < right; ++x) {
        const guint32 value = pixel(x - area.x, y - area.y);
        line[x] = over ? blend(value, line[x]) : value;
      }
    }
    cairo_surface_mark_dirty(surface_);
    return;
  }
  for (int top = area.y / shrink_; top * shrink_ < bottom; ++top) {
    auto* line = reinterpret_cast<guint32*>(pixels + static_cast<gsize>(top) * stride);
    const int y1 = std::max(area.y, top * shrink_);
    const int y2 = std::min(bottom, (top + 1) * shrink_);
    const int rows = std::min(height_, (top + 1) * shrink_) - top * shrink_;
    for (int left = area.x / shrink_; left * shrink_ < right; ++left) {
      const int x1 = std::max(area.x, left * shrink_);
      const int x2 = std::min(right, (left + 1) * shrink_);
      const int columns = std::min(width_, (left + 1) * shrink_) - left * shrink_;
      guint64 sum[4] = {};
      for (int y = y1; y < y2; ++y) {
        for (int x = x1; x < x2; ++x) {
          const guint32 value = pixel(x - area.x, y - area.y);
          for (int i = 0; i < 4; ++i) sum[i] += (value >> (8 * i)) & 0xff;
        }
      }
      const guint64 all = static_cast<guint64>(rows) * columns;
      // How much of what was there stays, in 1/255 pixels.
      const guint64 stays =
          over ? all * 255 - sum[3]
               : (all - static_cast<guint64>(y2 - y1) * (x2 - x1)) * 255;
      guint32 out = 0, alpha = 0;
      for (int i = 3; i >= 0; --i) {
        const guint64 below = (line[left] >> (8 * i)) & 0xff;
        guint32 value =
            (sum[i] * 255 + below * stays + all * 255 / 2) / (all * 255);
        value = std::min(value, i == 3 ? 255u : alpha);
        if (i == 3) alpha = value;
        out |= value << (8 * i);
      }
      line[left] = out;
    }
  }
  cairo_surface_mark_dirty(surface_);
}

// ---------------------------------------------------------------------------
// GIF.

bool Animation::start_gif() {
  if (size_ < 13 || (std::memcmp(data_, "GIF89a", 6) != 0 &&
                     std::memcmp(data_, "GIF87a", 6) != 0)) {
    return false;
  }
  gif_ = true;
  plays_ = 1;  // Unless it says something else.
  width_ = little16(data_ + 6);
  height_ = little16(data_ + 8);
  start_ = 13;
  if ((data_[10] & 0x80) != 0) {
    palette_ = start_;
    colours_ = 2 << (data_[10] & 7);
    start_ += colours_ * 3;
  }
  return start_ < size_;
}

// Behind the end of a list of blocks.
gsize Animation::skip_blocks(gsize at) const {
  while (at < size_ && data_[at] != 0) at += data_[at] + gsize{1};
  return std::min(at + 1, size_);
}

bool Animation::next_gif(Frame* frame) {
  *frame = Frame();
  frame->delay = 100000;
  frame->over = true;
  while (at_ + 2 < size_) {
    const guint8* at = data_ + at_;
    const gsize left = size_ - at_;
    if (at[0] == 0x21) {
      if (at[1] == 0xF9 && left >= 8 && at[2] >= 4) {
        const int delay = little16(at + 4);
        // Nobody means the shortest ones; browsers do the same.
        frame->delay = delay < 2 ? 100000 : delay * gint64{10000};
        frame->transparent = (at[3] & 1) != 0 ? at[6] : -1;
        const int dispose = (at[3] >> 2) & 7;
        frame->dispose = dispose == 2   ? Dispose::clear
                         : dispose == 3 ? Dispose::previous
                                        : Dispose::keep;
      } else if (at[1] == 0xFF && left >= 19 && surface_ == nullptr &&
                 std::memcmp(at + 2, "\x0BNETSCAPE2.0\x03\x01", 14) == 0) {
        const int again = little16(at + 16);
        plays_ = again == 0 ? 0 : again + 1;
      }
      at_ = skip_blocks(at_ + 2);
      continue;
    }
    if (at[0] != 0x2C || left < 11) return false;
    const int x = little16(at + 1), y = little16(at + 3);
    const int width = little16(at + 5), height = little16(at + 7);
    frame->area = {x, y, width, height};
    frame->interlaced = (at[9] & 0x40) != 0;
    frame->palette = palette_;
    frame->colours = colours_;
    at_ += 10;
    if ((at[9] & 0x80) != 0) {
      frame->palette = at_;
      frame->colours = 2 << (at[9] & 7);
      at_ += frame->colours * 3;
      if (at_ >= size_) return false;
    }
    frame->data = at_;
    at_ = frame->end = skip_blocks(at_ + 1);
    return true;
  }
  return false;
}

bool Animation::draw_gif(const Frame& frame) {
  const int width = frame.area.width, height = frame.area.height;
  if (width < 1 || height < 1 || width > kMaxPixels / height ||
      frame.area.x >= width_ || frame.area.y >= height_ || frame.colours == 0) {
    return false;
  }
  std::vector<guint8> pixels(static_cast<gsize>(width) * height);
  const gsize count = unpack_gif(data_, frame.data, frame.end, &pixels);
  if (count == 0) return false;
  guint32 colours[256] = {};  // Numbers without a colour are transparent.
  for (int i = 0; i < frame.colours; ++i) {
    const guint8* rgb = data_ + frame.palette + i * 3;
    colours[i] = 0xff000000u | rgb[0] << 16 | rgb[1] << 8 | rgb[2];
  }
  if (frame.transparent >= 0) colours[frame.transparent] = 0;
  std::vector<int> rows(height);  // Where each one is.
  int row = 0;
  if (frame.interlaced) {
    constexpr int kPasses[][2] = {{0, 8}, {4, 8}, {2, 4}, {1, 2}};
    for (const auto& pass : kPasses) {
      for (int y = pass[0]; y < height; y += pass[1]) rows[y] = row++;
    }
  } else {
    for (int& each : rows) each = row++;
  }
  // What lies outside of the picture is not shown.
  Frame inside = frame;
  inside.area.width = std::min(width, width_ - frame.area.x);
  inside.area.height = std::min(height, height_ - frame.area.y);
  begin(inside);
  paint(inside.area, true, [&](int x, int y) {
    const gsize at = static_cast<gsize>(rows[y]) * width + x;
    return at < count ? colours[pixels[at]] : 0u;
  });
  return true;
}

// ---------------------------------------------------------------------------
// Animated PNG: the frames are normal PNGs without their first lines, so each
// one gets those back and is read by cairo.

bool Animation::start_png() {
  if (size_ < 33 || std::memcmp(data_, "\x89PNG\r\n\x1a\n", 8) != 0 ||
      big32(data_ + 8) != 13 || !is_chunk(data_ + 8, "IHDR")) {
    return false;
  }
  const guint32 width = big32(data_ + 16), height = big32(data_ + 20);
  if (width > kMaxSide || height > kMaxSide) return false;
  width_ = width;
  height_ = height;
  head_.assign(reinterpret_cast<const char*>(data_), 33);
  bool moves = false;
  for (gsize at = 33; size_ - at >= 12;) {
    const guint8* chunk = data_ + at;
    const gsize length = big32(chunk);
    if (length > size_ - at - 12) break;
    if (is_chunk(chunk, "acTL") && length >= 8) {
      moves = true;
      plays_ = std::min<guint32>(big32(chunk + 12), G_MAXINT);
    } else if ((is_chunk(chunk, "PLTE") && length <= 768) ||
               (is_chunk(chunk, "tRNS") && length <= 256)) {
      if (head_.size() > 2048) return false;
      head_.append(reinterpret_cast<const char*>(chunk), length + 12);
    } else if (is_chunk(chunk, "fcTL") || is_chunk(chunk, "IDAT")) {
      start_ = at;
      return moves;
    }
    at += length + 12;
  }
  return false;
}

bool Animation::next_png(Frame* frame) {
  *frame = Frame();
  bool found = false;
  while (size_ - at_ >= 12) {
    const guint8* chunk = data_ + at_;
    const gsize length = big32(chunk);
    if (length > size_ - at_ - 12) break;
    if (is_chunk(chunk, "fcTL")) {
      if (found) break;
      if (length < 26) return false;
      const guint8* at = chunk + 8;
      const guint32 width = big32(at + 4), height = big32(at + 8);
      const guint32 x = big32(at + 12), y = big32(at + 16);
      const auto fits = [](guint32 from, guint32 count, int size) {
        return count > 0 && count <= guint32(size) && from <= size - count;
      };
      if (!fits(x, width, width_) || !fits(y, height, height_)) return false;
      frame->area = {static_cast<int>(x), static_cast<int>(y),
                     static_cast<int>(width), static_cast<int>(height)};
      const int part = big16(at + 20), whole = big16(at + 22);
      frame->delay = part * gint64{G_USEC_PER_SEC} / (whole == 0 ? 100 : whole);
      if (frame->delay < 10000) frame->delay = 100000;
      frame->dispose = at[24] == 1   ? Dispose::clear
                       : at[24] == 2 ? Dispose::previous
                                     : Dispose::keep;
      frame->over = at[25] == 1;
      found = true;
      frame->data = at_ + length + 12;
    } else if (is_chunk(chunk, "IEND")) {
      break;
    }
    at_ += length + 12;
  }
  frame->end = at_;
  return found;
}

bool Animation::draw_png(const Frame& frame) {
  std::string png = head_;
  const guint32 size[2] = {GUINT32_TO_BE(guint32(frame.area.width)),
                           GUINT32_TO_BE(guint32(frame.area.height))};
  std::memcpy(&png[16], size, 8);
  const guint32 sum = GUINT32_TO_BE(crc32(png.data() + 12, 17));
  std::memcpy(&png[29], &sum, 4);
  png.reserve(png.size() + frame.end - frame.data + 24);
  const gsize start = png.size();
  png.append("\0\0\0\0IDAT", 8);
  for (gsize at = frame.data; at + 12 <= frame.end;) {
    const guint8* chunk = data_ + at;
    const gsize length = big32(chunk);
    // Those behind the first frame have a number in front.
    const gsize extra = is_chunk(chunk, "fdAT") ? 4 : 0;
    if ((extra > 0 || is_chunk(chunk, "IDAT")) && length > extra) {
      png.append(reinterpret_cast<const char*>(chunk) + 8 + extra, length - extra);
    }
    at += length + 12;
  }
  if (png.size() == start + 8) return false;
  close_chunk(&png, start);
  const gsize end = png.size();
  png.append("\0\0\0\0IEND", 8);
  close_chunk(&png, end);

  struct Reader {
    const std::string& png;
    gsize at;
  } reader{png, 0};
  cairo_surface_t* picture = cairo_image_surface_create_from_png_stream(
      [](void* data, unsigned char* out, unsigned int count) {
        auto* reader = static_cast<Reader*>(data);
        if (count > reader->png.size() - reader->at) return CAIRO_STATUS_READ_ERROR;
        std::memcpy(out, reader->png.data() + reader->at, count);
        reader->at += count;
        return CAIRO_STATUS_SUCCESS;
      },
      &reader);
  if (cairo_surface_status(picture) == CAIRO_STATUS_SUCCESS &&
      cairo_image_surface_get_format(picture) != CAIRO_FORMAT_ARGB32 &&
      cairo_image_surface_get_format(picture) != CAIRO_FORMAT_RGB24) {
    // More than 8 bits a colour.
    cairo_surface_t* plain = cairo_image_surface_create(
        CAIRO_FORMAT_ARGB32, frame.area.width, frame.area.height);
    cairo_t* cr = cairo_create(plain);
    cairo_set_source_surface(cr, picture, 0, 0);
    cairo_paint(cr);
    cairo_destroy(cr);
    cairo_surface_destroy(picture);
    picture = plain;
  }
  if (cairo_surface_status(picture) != CAIRO_STATUS_SUCCESS ||
      cairo_image_surface_get_width(picture) != frame.area.width ||
      cairo_image_surface_get_height(picture) != frame.area.height) {
    cairo_surface_destroy(picture);
    return false;
  }
  const guint32 opaque =
      cairo_image_surface_get_format(picture) == CAIRO_FORMAT_RGB24 ? 0xff000000u : 0;
  cairo_surface_flush(picture);
  const guint8* pixels = cairo_image_surface_get_data(picture);
  const int stride = cairo_image_surface_get_stride(picture);
  begin(frame);
  paint(frame.area, frame.over, [&](int x, int y) {
    return reinterpret_cast<const guint32*>(pixels +
                                            static_cast<gsize>(y) * stride)[x] |
           opaque;
  });
  cairo_surface_destroy(picture);
  return true;
}

// ---------------------------------------------------------------------------
// Video.

namespace {

std::string player_path() {
  gchar* self = g_file_read_link("/proc/self/exe", nullptr);
  if (self == nullptr) return "";
  gchar* folder = g_path_get_dirname(self);
  gchar* path = g_build_filename(folder, "tintcade-video", nullptr);
  const std::string out =
      g_file_test(path, G_FILE_TEST_IS_EXECUTABLE) ? path : "";
  g_free(path);
  g_free(folder);
  g_free(self);
  return out;
}

}  // namespace

struct Video::Download {
  Video* video;  // Gone when this was cancelled.
  GCancellable* cancel;
  SoupMessage* message;
  GInputStream* stream = nullptr;
  int file = -1;
  gsize size = 0;
  char buffer[32 * 1024];

  ~Download() {
    if (file >= 0) close(file);
    if (stream != nullptr) g_object_unref(stream);
    g_object_unref(message);
    g_object_unref(cancel);
  }
};

bool Video::available() {
  static const bool found = !player_path().empty();
  return found;
}

Video::Video(SoupSession* soup, const std::string& addresses, int width, int height,
             std::function<void()> changed)
    : soup_(static_cast<SoupSession*>(g_object_ref(soup))),
      width_(std::max(width, 1)),
      height_(std::max(height, 1)),
      changed_(std::move(changed)),
      cancel_(g_cancellable_new()) {
  gchar** parts = g_strsplit(addresses.c_str(), " ", 8);
  for (gchar** part = parts; *part != nullptr; ++part) {
    if (image_host_allowed(*part)) addresses_.push_back(*part);
  }
  g_strfreev(parts);
  const double fits =
      std::sqrt(kPipeBytes / 4.0 / (static_cast<double>(width_) * height_));
  if (fits < 1) {
    width_ = std::max<int>(1, width_ * fits);
    height_ = std::max<int>(1, height_ * fits);
  }
  load();
}

Video::~Video() {
  g_cancellable_cancel(cancel_);
  g_object_unref(cancel_);
  stop();
  if (file_ >= 0) close(file_);
  g_object_unref(soup_);
}

void Video::load() {
  if (addresses_.empty()) return;
  SoupMessage* message =
      soup_message_new(SOUP_METHOD_GET, addresses_.front().c_str());
  addresses_.erase(addresses_.begin());
  if (message == nullptr) return load();
  // It could lead anywhere.
  soup_message_add_flags(message, SOUP_MESSAGE_NO_REDIRECT);
  SoupMessageHeaders* headers = soup_message_get_request_headers(message);
  soup_message_headers_replace(headers, "User-Agent", "Tintcade/1.0");
  soup_message_headers_replace(headers, "Accept", "video/*");
  auto* download = new Download{
      this, static_cast<GCancellable*>(g_object_ref(cancel_)), message};
  soup_session_send_async(soup_, message, G_PRIORITY_LOW, cancel_, on_answer,
                          download);
}

void Video::on_answer(GObject* source, GAsyncResult* result, gpointer data) {
  auto* download = static_cast<Download*>(data);
  download->stream =
      soup_session_send_finish(SOUP_SESSION(source), result, nullptr);
  if (g_cancellable_is_cancelled(download->cancel)) {
    delete download;
    return;
  }
  if (download->stream != nullptr &&
      soup_message_get_status(download->message) == SOUP_STATUS_OK) {
    download->file = hidden_file();
  }
  if (download->file < 0) {
    download->video->failed();
    delete download;
    return;
  }
  g_input_stream_read_async(download->stream, download->buffer,
                            sizeof(download->buffer), G_PRIORITY_LOW,
                            download->cancel, on_bytes, download);
}

void Video::on_bytes(GObject* source, GAsyncResult* result, gpointer data) {
  auto* download = static_cast<Download*>(data);
  const gssize count =
      g_input_stream_read_finish(G_INPUT_STREAM(source), result, nullptr);
  if (g_cancellable_is_cancelled(download->cancel)) {
    delete download;
    return;
  }
  Video* video = download->video;
  if (count > 0) {
    download->size += count;
    if (download->size <= kMaxVideoBytes &&
        write_all(download->file, download->buffer, count)) {
      g_input_stream_read_async(download->stream, download->buffer,
                                sizeof(download->buffer), G_PRIORITY_LOW,
                                download->cancel, on_bytes, download);
      return;
    }
    video->failed();
  } else if (count < 0 || download->size == 0) {
    video->failed();
  } else {
    std::swap(video->file_, download->file);
    video->changed_();
  }
  delete download;
}

// Tries the next address, if there is one.
void Video::failed() {
  stop();
  if (file_ >= 0) close(file_);
  file_ = -1;
  load();
}

void Video::start() {
  if (process_ != nullptr || file_ < 0) return;
  const std::string path = player_path();
  const std::string width = std::to_string(width_), height = std::to_string(height_);
  const std::string fps = std::to_string(kFps);
  const gchar* arguments[] = {path.c_str(),   "/proc/self/fd/3", width.c_str(),
                              height.c_str(), fps.c_str(),       nullptr};
  GSubprocessLauncher* launcher = g_subprocess_launcher_new(
      static_cast<GSubprocessFlags>(G_SUBPROCESS_FLAGS_STDOUT_PIPE |
                                    G_SUBPROCESS_FLAGS_STDERR_SILENCE));
  g_subprocess_launcher_take_fd(launcher, fcntl(file_, F_DUPFD_CLOEXEC, 0), 3);
  process_ = g_subprocess_launcher_spawnv(launcher, arguments, nullptr);
  g_object_unref(launcher);
  if (process_ == nullptr) return failed();
  pipe_ = g_unix_input_stream_get_fd(
      G_UNIX_INPUT_STREAM(g_subprocess_get_stdout_pipe(process_)));
  g_unix_set_fd_nonblocking(pipe_, TRUE, nullptr);
  fcntl(pipe_, F_SETPIPE_SZ, kPipeBytes);
  surface_ = cairo_image_surface_create(CAIRO_FORMAT_RGB24, width_, height_);
  if (cairo_surface_status(surface_) != CAIRO_STATUS_SUCCESS) return failed();
  read();
}

void Video::stop() {
  if (watch_ != 0) g_source_remove(watch_);
  watch_ = 0;
  if (process_ != nullptr) {
    g_subprocess_force_exit(process_);
    g_object_unref(process_);  // Closes the pipe.
    process_ = nullptr;
  }
  pipe_ = -1;
  if (surface_ != nullptr) cairo_surface_destroy(surface_);
  surface_ = nullptr;
  shown_ = false;
  filled_ = 0;
}

void Video::read() {
  if (process_ == nullptr || watch_ != 0 || take()) return;
  watch_ = g_unix_fd_add(
      pipe_, static_cast<GIOCondition>(G_IO_IN | G_IO_HUP | G_IO_ERR),
      [](gint, GIOCondition, gpointer data) -> gboolean {
        auto* video = static_cast<Video*>(data);
        const guint watch = std::exchange(video->watch_, 0);
        if (video->take()) return G_SOURCE_REMOVE;
        video->watch_ = watch;
        return G_SOURCE_CONTINUE;
      },
      this);
}

bool Video::take() {
  cairo_surface_flush(surface_);
  guint8* pixels = cairo_image_surface_get_data(surface_);
  const gsize size = static_cast<gsize>(width_) * height_ * 4;
  while (filled_ < size) {
    const ssize_t count = ::read(pipe_, pixels + filled_, size - filled_);
    if (count > 0) {
      filled_ += count;
    } else if (count < 0 && errno == EINTR) {
      continue;
    } else if (count < 0 && errno == EAGAIN) {
      return false;
    } else {
      // It could not play this one.
      failed();
      return true;
    }
  }
  filled_ = 0;
  shown_ = true;
  cairo_surface_mark_dirty(surface_);
  changed_();
  return true;
}
