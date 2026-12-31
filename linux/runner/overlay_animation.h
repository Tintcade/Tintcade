#ifndef TINTCADE_OVERLAY_ANIMATION_H_
#define TINTCADE_OVERLAY_ANIMATION_H_

#include <cairo.h>
#include <gio/gio.h>
#include <libsoup/soup.h>

#include <functional>
#include <memory>
#include <string>
#include <vector>

// A GIF or an animated PNG. Only the file and the frame that shows are kept, so
// it takes little more memory than a picture that stands still.
class Animation {
 public:
  // Null unless the file moves and can be read. With [width] and [height] it is
  // kept smaller when it is shown at less than half its size; 0 for a height
  // that follows.
  static std::unique_ptr<Animation> open(GBytes* file, int width, int height);
  ~Animation();
  Animation(const Animation&) = delete;
  Animation& operator=(const Animation&) = delete;

  // Goes to the next frame and tells for how many microseconds it shows. 0 when
  // it is over and the last one stays.
  gint64 advance();
  // How long the first frame shows, which is there from the start.
  gint64 first_delay() const { return first_delay_; }
  cairo_surface_t* surface() const { return surface_; }

 private:
  struct Area {
    int x = 0, y = 0, width = 0, height = 0;
  };
  enum class Dispose { keep, clear, previous };
  struct Frame {
    Area area;
    gint64 delay = 0;
    Dispose dispose = Dispose::keep;
    bool over = false;  // What is transparent lets the frame before through.
    int transparent = -1;
    bool interlaced = false;
    gsize palette = 0;  // Where it starts.
    int colours = 0;
    gsize data = 0, end = 0;  // Where the pixels are.
  };

  Animation() = default;
  bool start_gif();
  bool start_png();
  bool next(Frame* frame) { return gif_ ? next_gif(frame) : next_png(frame); }
  bool next_gif(Frame* frame);
  bool next_png(Frame* frame);
  gsize skip_blocks(gsize at) const;
  bool draw(const Frame& frame);
  bool draw_gif(const Frame& frame);
  bool draw_png(const Frame& frame);
  void begin(const Frame& frame);
  void finish_last();
  void clear();
  template <class Pixel>
  void paint(const Area& area, bool over, Pixel pixel);
  void copy_saved(const Area& area, bool save);

  GBytes* file_ = nullptr;
  const guint8* data_ = nullptr;
  gsize size_ = 0;
  bool mapped_ = false;  // The file is on disk, not in memory.
  bool gif_ = false;
  int width_ = 0, height_ = 0;  // Of the file.
  int shrink_ = 1;              // So many pixels a side become one.
  cairo_surface_t* surface_ = nullptr;
  gsize start_ = 0, at_ = 0;  // The first frame and the next one.
  int plays_ = 0;             // How often it may start, 0 for always.
  int shown_ = 0;             // Frames since it started.
  gint64 first_delay_ = 0;
  Area last_;
  Dispose dispose_ = Dispose::keep;
  std::vector<guint32> saved_;  // What a frame hides only for a moment.
  gsize palette_ = 0;           // GIF: the one for all frames.
  int colours_ = 0;
  std::string head_;  // PNG: what every frame needs to be a file of its own.
};

// A video from the internet without its sound, played by tintcade-video. That
// only runs between start() and stop(), and takes its memory with it.
class Video {
 public:
  static constexpr int kFps = 24;
  // Whether this build of Tintcade can play videos.
  static bool available();
  // [addresses] has spaces in between; the first one that works is used.
  // [changed] is called when it can start and when a new picture is there.
  Video(SoupSession* soup, const std::string& addresses, int width, int height,
        std::function<void()> changed);
  ~Video();
  Video(const Video&) = delete;
  Video& operator=(const Video&) = delete;

  bool ready() const { return file_ >= 0; }
  bool running() const { return process_ != nullptr; }
  void start();
  void stop();
  // Gets the next picture, now or as soon as it is there.
  void read();
  bool reading() const { return watch_ != 0; }
  // Null until there is a picture.
  cairo_surface_t* surface() const { return shown_ ? surface_ : nullptr; }

  // Kept by the one who draws it.
  gint64 due = 0;
  gint64 seen = 0;
  bool drawn = false;

 private:
  struct Download;
  void load();
  void failed();
  bool take();  // False when it has to wait for more.
  static void on_answer(GObject* source, GAsyncResult* result, gpointer data);
  static void on_bytes(GObject* source, GAsyncResult* result, gpointer data);

  SoupSession* soup_;
  std::vector<std::string> addresses_;  // The ones that are left.
  int width_, height_;
  std::function<void()> changed_;
  GCancellable* cancel_;
  int file_ = -1;
  GSubprocess* process_ = nullptr;
  int pipe_ = -1;  // Belongs to the process.
  guint watch_ = 0;
  gsize filled_ = 0;
  bool shown_ = false;
  cairo_surface_t* surface_ = nullptr;
};

#endif  // TINTCADE_OVERLAY_ANIMATION_H_
