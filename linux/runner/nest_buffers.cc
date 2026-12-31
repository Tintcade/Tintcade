#include <drm_fourcc.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <xcb/dri3.h>
#include <xcb/shm.h>

#include <algorithm>
#include <cstring>

#include "linux-dmabuf-v1-server.h"
#include "nest.h"

namespace {

struct Format {
  uint32_t code;
  uint32_t unused;
  uint64_t modifier;
};

std::vector<Format> formats;
dev_t device = 0;
int card = -1;
int table = -1;

// Shared with the X server while pictures come in.
struct Shared {
  xcb_shm_seg_t segment = XCB_NONE;
  uint8_t* data = nullptr;
  size_t size = 0;
  wl_event_source* timer = nullptr;
} shared;

void drop_shared() {
  if (shared.segment != XCB_NONE) xcb_shm_detach(nest.x, shared.segment);
  if (shared.data != nullptr) munmap(shared.data, shared.size);
  shared.segment = XCB_NONE;
  shared.data = nullptr;
  shared.size = 0;
}

bool have_shared(size_t size) {
  if (shared.size >= size) return true;
  drop_shared();
  const int fd = memfd_create("tintcade-nest", MFD_CLOEXEC);
  if (fd < 0) return false;
  void* data = MAP_FAILED;
  if (ftruncate(fd, static_cast<off_t>(size)) == 0) {
    data = mmap(nullptr, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
  }
  if (data == MAP_FAILED) {
    close(fd);
    return false;
  }
  shared.data = static_cast<uint8_t*>(data);
  shared.size = size;
  shared.segment = xcb_generate_id(nest.x);
  xcb_shm_attach_fd(nest.x, shared.segment, fd, 0);  // Closes it.
  return true;
}

xcb_render_picture_t picture_of(xcb_pixmap_t pixmap, bool opaque) {
  const xcb_render_picture_t picture = xcb_generate_id(nest.x);
  // Its edges stay sharp when it is made larger.
  const uint32_t repeat = XCB_RENDER_REPEAT_PAD;
  xcb_render_create_picture(nest.x, picture, pixmap, opaque ? nest.rgb : nest.argb,
                            XCB_RENDER_CP_REPEAT, &repeat);
  return picture;
}

struct Planes {
  int fd[4] = {-1, -1, -1, -1};
  uint32_t offset[4] = {}, stride[4] = {};
  uint64_t modifier = 0;
  bool used = false;
  ~Planes() {
    for (const int one : fd) {
      if (one >= 0) close(one);
    }
  }
};

const struct wl_buffer_interface buffer_requests = {destroy_resource};

void buffer_gone(Buffer* buffer) {
  buffer->resource = nullptr;
  if (buffer->locks == 0) delete buffer;
}

std::shared_ptr<Pixmap> import(Planes* planes, int width, int height, uint32_t code) {
  const bool opaque = code == DRM_FORMAT_XRGB8888;
  if (!opaque && code != DRM_FORMAT_ARGB8888) return nullptr;
  uint8_t count = 0;
  while (count < 4 && planes->fd[count] >= 0) ++count;
  if (count == 0 || width < 1 || height < 1 || width > 32767 || height > 32767) {
    return nullptr;
  }
  auto image = std::make_shared<Pixmap>();
  image->pixmap = xcb_generate_id(nest.x);
  const auto cookie = xcb_dri3_pixmap_from_buffers_checked(
      nest.x, image->pixmap, nest.screen->root, count, static_cast<uint16_t>(width),
      static_cast<uint16_t>(height), planes->stride[0], planes->offset[0],
      planes->stride[1], planes->offset[1], planes->stride[2], planes->offset[2],
      planes->stride[3], planes->offset[3], opaque ? 24 : 32, 32, planes->modifier,
      planes->fd);
  for (int& fd : planes->fd) fd = -1;  // Closed now.
  if (xcb_generic_error_t* error = xcb_request_check(nest.x, cookie)) {
    free(error);
    image->pixmap = XCB_NONE;
    return nullptr;
  }
  image->width = width;
  image->height = height;
  image->opaque = opaque;
  image->picture = picture_of(image->pixmap, opaque);
  return image;
}

void create_buffer(wl_client* client, wl_resource* resource, uint32_t id, int32_t width,
                   int32_t height, uint32_t code) {
  auto* planes = from<Planes>(resource);
  if (planes->used) {
    wl_resource_post_error(resource, ZWP_LINUX_BUFFER_PARAMS_V1_ERROR_ALREADY_USED,
                           "used before");
    return;
  }
  planes->used = true;
  std::shared_ptr<Pixmap> image = import(planes, width, height, code);
  if (image == nullptr && id == 0) {
    zwp_linux_buffer_params_v1_send_failed(resource);
    return;
  }
  if (image == nullptr) {
    wl_resource_post_error(resource, ZWP_LINUX_BUFFER_PARAMS_V1_ERROR_INVALID_WL_BUFFER,
                           "cannot be shown");
    return;
  }
  auto* buffer = new Buffer();
  buffer->image = std::move(image);
  buffer->resource = wl_resource_create(client, &wl_buffer_interface, 1, id);
  wl_resource_set_implementation(
      buffer->resource, &buffer_requests, buffer,
      [](wl_resource* gone) { buffer_gone(from<Buffer>(gone)); });
  if (id == 0) zwp_linux_buffer_params_v1_send_created(resource, buffer->resource);
}

const struct zwp_linux_buffer_params_v1_interface params_requests = {
    destroy_resource,
    [](wl_client*, wl_resource* resource, int32_t fd, uint32_t plane, uint32_t offset,
       uint32_t stride, uint32_t high, uint32_t low) {
      auto* planes = from<Planes>(resource);
      if (plane >= 4 || planes->fd[plane] >= 0) {
        close(fd);
        wl_resource_post_error(resource, ZWP_LINUX_BUFFER_PARAMS_V1_ERROR_PLANE_IDX,
                               "no such plane");
        return;
      }
      planes->fd[plane] = fd;
      planes->offset[plane] = offset;
      planes->stride[plane] = stride;
      planes->modifier = (static_cast<uint64_t>(high) << 32) | low;
    },
    [](wl_client* client, wl_resource* resource, int32_t width, int32_t height,
       uint32_t code, uint32_t) {
      create_buffer(client, resource, 0, width, height, code);
    },
    [](wl_client* client, wl_resource* resource, uint32_t id, int32_t width,
       int32_t height, uint32_t code, uint32_t) {
      create_buffer(client, resource, id, width, height, code);
    },
};

const struct zwp_linux_dmabuf_feedback_v1_interface feedback_requests = {
    destroy_resource};

void send_feedback(wl_client* client, wl_resource* resource, uint32_t id) {
  wl_resource* made = wl_resource_create(client, &zwp_linux_dmabuf_feedback_v1_interface,
                                         wl_resource_get_version(resource), id);
  wl_resource_set_implementation(made, &feedback_requests, nullptr, nullptr);
  zwp_linux_dmabuf_feedback_v1_send_format_table(
      made, table, static_cast<uint32_t>(formats.size() * sizeof(Format)));
  wl_array of{};
  wl_array_init(&of);
  std::memcpy(wl_array_add(&of, sizeof(device)), &device, sizeof(device));
  zwp_linux_dmabuf_feedback_v1_send_main_device(made, &of);
  zwp_linux_dmabuf_feedback_v1_send_tranche_target_device(made, &of);
  wl_array_release(&of);
  zwp_linux_dmabuf_feedback_v1_send_tranche_flags(made, 0);
  wl_array all{};
  wl_array_init(&all);
  for (size_t i = 0; i < formats.size(); ++i) {
    *static_cast<uint16_t*>(wl_array_add(&all, 2)) = static_cast<uint16_t>(i);
  }
  zwp_linux_dmabuf_feedback_v1_send_tranche_formats(made, &all);
  wl_array_release(&all);
  zwp_linux_dmabuf_feedback_v1_send_tranche_done(made);
  zwp_linux_dmabuf_feedback_v1_send_done(made);
}

const struct zwp_linux_dmabuf_v1_interface dmabuf_requests = {
    destroy_resource,
    [](wl_client* client, wl_resource* resource, uint32_t id) {
      wl_resource* made =
          wl_resource_create(client, &zwp_linux_buffer_params_v1_interface,
                             wl_resource_get_version(resource), id);
      wl_resource_set_implementation(made, &params_requests, new Planes(),
                                     [](wl_resource* gone) { delete from<Planes>(gone); });
    },
    send_feedback,
    [](wl_client* client, wl_resource* resource, uint32_t id, wl_resource*) {
      send_feedback(client, resource, id);
    },
};

void bind_dmabuf(wl_client* client, void*, uint32_t version, uint32_t id) {
  wl_resource* made = wl_resource_create(client, &zwp_linux_dmabuf_v1_interface,
                                         static_cast<int>(version), id);
  wl_resource_set_implementation(made, &dmabuf_requests, nullptr, nullptr);
  if (version >= ZWP_LINUX_DMABUF_V1_GET_DEFAULT_FEEDBACK_SINCE_VERSION) return;
  for (const Format& format : formats) {
    if (version >= ZWP_LINUX_DMABUF_V1_MODIFIER_SINCE_VERSION) {
      zwp_linux_dmabuf_v1_send_modifier(made, format.code,
                                        static_cast<uint32_t>(format.modifier >> 32),
                                        static_cast<uint32_t>(format.modifier));
    } else if (format.modifier == DRM_FORMAT_MOD_INVALID) {
      zwp_linux_dmabuf_v1_send_format(made, format.code);
    }
  }
}

// What the X server can show without a copy.
void find_formats() {
  const auto* extension = xcb_get_extension_data(nest.x, &xcb_dri3_id);
  if (extension == nullptr || extension->present == 0) return;
  auto* version = xcb_dri3_query_version_reply(
      nest.x, xcb_dri3_query_version(nest.x, 1, 2), nullptr);
  const bool enough = version != nullptr &&
                      (version->major_version > 1 || version->minor_version >= 2);
  free(version);
  if (!enough) return;
  auto* open = xcb_dri3_open_reply(
      nest.x, xcb_dri3_open(nest.x, nest.screen->root, XCB_NONE), nullptr);
  if (open == nullptr) return;
  const int fd = xcb_dri3_open_reply_fds(nest.x, open)[0];
  struct stat about {};
  if (fstat(fd, &about) == 0) device = about.st_rdev;
  card = fd;
  free(open);
  if (device == 0) return;
  for (const uint32_t code : {DRM_FORMAT_ARGB8888, DRM_FORMAT_XRGB8888}) {
    auto* reply = xcb_dri3_get_supported_modifiers_reply(
        nest.x,
        xcb_dri3_get_supported_modifiers(nest.x, nest.screen->root,
                                         code == DRM_FORMAT_ARGB8888 ? 32 : 24, 32),
        nullptr);
    if (reply == nullptr) continue;
    const uint64_t* all = xcb_dri3_get_supported_modifiers_screen_modifiers(reply);
    const int count = xcb_dri3_get_supported_modifiers_screen_modifiers_length(reply);
    for (int i = 0; i < count; ++i) formats.push_back({code, 0, all[i]});
    free(reply);
  }
  if (formats.empty()) return;
  const size_t size = formats.size() * sizeof(Format);
  table = memfd_create("tintcade-formats", MFD_CLOEXEC | MFD_ALLOW_SEALING);
  if (table < 0 || write(table, formats.data(), size) != static_cast<ssize_t>(size)) {
    formats.clear();
    return;
  }
  fcntl(table, F_ADD_SEALS, F_SEAL_SHRINK | F_SEAL_GROW | F_SEAL_WRITE | F_SEAL_SEAL);
}

}  // namespace

Buffer* Buffer::of(wl_resource* resource) {
  if (wl_resource_instance_of(resource, &wl_buffer_interface, &buffer_requests)) {
    return from<Buffer>(resource);
  }
  const auto gone = [](wl_listener* listener, void*) {
    Buffer* buffer = wl_container_of(listener, buffer, destroyed);
    buffer_gone(buffer);
  };
  if (wl_listener* known = wl_resource_get_destroy_listener(resource, gone)) {
    Buffer* buffer = wl_container_of(known, buffer, destroyed);
    return buffer;
  }
  auto* buffer = new Buffer();
  buffer->resource = resource;
  buffer->destroyed.notify = gone;
  wl_resource_add_destroy_listener(resource, &buffer->destroyed);
  return buffer;
}

void Buffer::unlock() {
  if (--locks > 0) return;
  for (const SyncPoint& point : releases) point.signal();
  releases.clear();
  if (resource != nullptr) {
    wl_buffer_send_release(resource);
  } else {
    delete this;
  }
}

std::shared_ptr<Pixmap> upload(wl_shm_buffer* buffer, std::shared_ptr<Pixmap> last,
                               const Box& damage) {
  const int width = wl_shm_buffer_get_width(buffer);
  const int height = wl_shm_buffer_get_height(buffer);
  const int stride = wl_shm_buffer_get_stride(buffer);
  const bool opaque = wl_shm_buffer_get_format(buffer) == WL_SHM_FORMAT_XRGB8888;
  if (width > 32767 || height > 32767) return nullptr;
  Box part = damage;
  if (last == nullptr || last->width != width || last->height != height ||
      last->opaque != opaque) {
    last = std::make_shared<Pixmap>();
    last->width = width;
    last->height = height;
    last->opaque = opaque;
    last->pixmap = xcb_generate_id(nest.x);
    xcb_create_pixmap(nest.x, opaque ? 24 : 32, last->pixmap, nest.screen->root,
                      static_cast<uint16_t>(width), static_cast<uint16_t>(height));
    last->picture = picture_of(last->pixmap, opaque);
    part = {0, 0, width, height};
  }
  const int right = std::min(width, part.x + part.w);
  const int bottom = std::min(height, part.y + part.h);
  part.x = std::max(0, part.x);
  part.y = std::max(0, part.y);
  part.w = right - part.x;
  part.h = bottom - part.y;
  if (part.empty()) return last;
  const size_t line = static_cast<size_t>(part.w) * 4;
  if (!have_shared(line * static_cast<size_t>(part.h))) return last;
  wl_shm_buffer_begin_access(buffer);
  const auto* data = static_cast<const uint8_t*>(wl_shm_buffer_get_data(buffer));
  for (int y = 0; y < part.h; ++y) {
    std::memcpy(shared.data + line * static_cast<size_t>(y),
                data + static_cast<ptrdiff_t>(part.y + y) * stride + part.x * 4, line);
  }
  wl_shm_buffer_end_access(buffer);
  static const xcb_gcontext_t deep = xcb_generate_id(nest.x);
  static const xcb_gcontext_t flat = xcb_generate_id(nest.x);
  static bool made[2] = {false, false};
  const xcb_gcontext_t gc = opaque ? flat : deep;
  if (!made[opaque ? 1 : 0]) {
    made[opaque ? 1 : 0] = true;
    xcb_create_gc(nest.x, gc, last->pixmap, 0, nullptr);
  }
  const auto put = xcb_shm_put_image_checked(
      nest.x, last->pixmap, gc, static_cast<uint16_t>(part.w),
      static_cast<uint16_t>(part.h), 0, 0, static_cast<uint16_t>(part.w),
      static_cast<uint16_t>(part.h), static_cast<int16_t>(part.x),
      static_cast<int16_t>(part.y), opaque ? 24 : 32, XCB_IMAGE_FORMAT_Z_PIXMAP, 0,
      shared.segment, 0);
  free(xcb_request_check(nest.x, put));  // It has read all of it after this.
  // A program that has nothing new to show needs none of it.
  wl_event_source_timer_update(shared.timer, 1500);
  return last;
}

void init_buffers() {
  shared.timer = wl_event_loop_add_timer(
      nest.loop,
      [](void*) {
        drop_shared();
        return 0;
      },
      nullptr);
  free(xcb_shm_query_version_reply(nest.x, xcb_shm_query_version(nest.x), nullptr));
  wl_display_init_shm(nest.display);
  find_formats();
  if (formats.empty()) {
    if (card >= 0) close(card);
    return;
  }
  wl_global_create(nest.display, &zwp_linux_dmabuf_v1_interface, 4, nullptr, bind_dmabuf);
  init_sync(card);
}
