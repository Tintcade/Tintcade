#include <drm.h>
#include <fcntl.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>

#include <cerrno>

#include "linux-drm-syncobj-v1-server.h"
#include "nest.h"

// Programs hand over pictures the graphics card is still drawing. With NVIDIA
// nobody else knows when one is done, so they have to say it themselves.

namespace {

int card = -1;

int ask(unsigned long what, void* arg) {
  int result = 0;
  do {
    result = ioctl(card, what, arg);
  } while (result != 0 && (errno == EINTR || errno == EAGAIN));
  return result;
}

struct Points {
  Surface* surface = nullptr;
  wl_listener surface_gone{};
};

void forget(Points* points) {
  if (points->surface == nullptr) return;
  points->surface->sync_points = nullptr;
  points->surface->acquire = points->surface->release = SyncPoint();
  points->surface = nullptr;
  wl_list_remove(&points->surface_gone.link);
}

void set_point(wl_resource* resource, wl_resource* timeline, uint32_t high, uint32_t low,
               SyncPoint Surface::* which) {
  Surface* surface = from<Points>(resource)->surface;
  if (surface == nullptr) {
    wl_resource_post_error(resource, WP_LINUX_DRM_SYNCOBJ_SURFACE_V1_ERROR_NO_SURFACE,
                           "the surface is gone");
    return;
  }
  surface->*which = {*from<std::shared_ptr<Timeline>>(timeline),
                     (static_cast<uint64_t>(high) << 32) | low};
}

const struct wp_linux_drm_syncobj_surface_v1_interface points_requests = {
    destroy_resource,
    [](wl_client*, wl_resource* resource, wl_resource* timeline, uint32_t high,
       uint32_t low) { set_point(resource, timeline, high, low, &Surface::acquire); },
    [](wl_client*, wl_resource* resource, wl_resource* timeline, uint32_t high,
       uint32_t low) { set_point(resource, timeline, high, low, &Surface::release); },
};

const struct wp_linux_drm_syncobj_timeline_v1_interface timeline_requests = {
    destroy_resource};

const struct wp_linux_drm_syncobj_manager_v1_interface manager_requests = {
    destroy_resource,
    [](wl_client* client, wl_resource* resource, uint32_t id, wl_resource* of) {
      auto* surface = from<Surface>(of);
      if (surface->sync_points != nullptr) {
        wl_resource_post_error(resource,
                               WP_LINUX_DRM_SYNCOBJ_MANAGER_V1_ERROR_SURFACE_EXISTS,
                               "the surface has one");
        return;
      }
      auto* points = new Points();
      points->surface = surface;
      points->surface_gone.notify = [](wl_listener* listener, void*) {
        Points* points = wl_container_of(listener, points, surface_gone);
        points->surface = nullptr;
        wl_list_remove(&points->surface_gone.link);
      };
      wl_resource_add_destroy_listener(of, &points->surface_gone);
      wl_resource* made = wl_resource_create(
          client, &wp_linux_drm_syncobj_surface_v1_interface, 1, id);
      wl_resource_set_implementation(made, &points_requests, points,
                                     [](wl_resource* gone) {
                                       auto* points = from<Points>(gone);
                                       forget(points);
                                       delete points;
                                     });
      surface->sync_points = made;
    },
    [](wl_client* client, wl_resource* resource, uint32_t id, int32_t fd) {
      drm_syncobj_handle get{};
      get.fd = fd;
      const bool known = ask(DRM_IOCTL_SYNCOBJ_FD_TO_HANDLE, &get) == 0;
      close(fd);
      if (!known) {
        wl_resource_post_error(resource,
                               WP_LINUX_DRM_SYNCOBJ_MANAGER_V1_ERROR_INVALID_TIMELINE,
                               "not a timeline");
        return;
      }
      wl_resource* made = wl_resource_create(
          client, &wp_linux_drm_syncobj_timeline_v1_interface, 1, id);
      wl_resource_set_implementation(
          made, &timeline_requests,
          new std::shared_ptr<Timeline>(std::make_shared<Timeline>(get.handle)),
          [](wl_resource* gone) { delete from<std::shared_ptr<Timeline>>(gone); });
    },
};

}  // namespace

Timeline::~Timeline() {
  drm_syncobj_destroy gone{};
  gone.handle = handle;
  ask(DRM_IOCTL_SYNCOBJ_DESTROY, &gone);
}

void SyncPoint::wait() const {
  timespec now{};
  clock_gettime(CLOCK_MONOTONIC, &now);
  drm_syncobj_timeline_wait wait{};
  wait.handles = reinterpret_cast<uintptr_t>(&timeline->handle);
  wait.points = reinterpret_cast<uintptr_t>(&value);
  wait.count_handles = 1;
  wait.flags = DRM_SYNCOBJ_WAIT_FLAGS_WAIT_FOR_SUBMIT;
  // One that hangs must not take its windows with it.
  wait.timeout_nsec = now.tv_sec * 1000000000LL + now.tv_nsec + 250000000LL;
  ask(DRM_IOCTL_SYNCOBJ_TIMELINE_WAIT, &wait);
}

void SyncPoint::signal() const {
  drm_syncobj_timeline_array done{};
  done.handles = reinterpret_cast<uintptr_t>(&timeline->handle);
  done.points = reinterpret_cast<uintptr_t>(&value);
  done.count_handles = 1;
  ask(DRM_IOCTL_SYNCOBJ_TIMELINE_SIGNAL, &done);
}

bool Surface::take_sync_points() {
  if (sync_points == nullptr) return true;
  const SyncPoint ready = std::move(acquire), done = std::move(release);
  acquire = release = SyncPoint();
  const auto wrong = [this](uint32_t code, const char* why) {
    wl_resource_post_error(sync_points, code, "%s", why);
    return false;
  };
  if (!pending.attached || pending.buffer == nullptr) {
    if (ready.timeline == nullptr && done.timeline == nullptr) return true;
    return wrong(WP_LINUX_DRM_SYNCOBJ_SURFACE_V1_ERROR_NO_BUFFER, "no buffer");
  }
  if (pending.buffer->image == nullptr) {
    if (ready.timeline == nullptr && done.timeline == nullptr) return true;
    return wrong(WP_LINUX_DRM_SYNCOBJ_SURFACE_V1_ERROR_UNSUPPORTED_BUFFER,
                 "not in graphics memory");
  }
  if (ready.timeline == nullptr) {
    return wrong(WP_LINUX_DRM_SYNCOBJ_SURFACE_V1_ERROR_NO_ACQUIRE_POINT, "no acquire point");
  }
  if (done.timeline == nullptr) {
    return wrong(WP_LINUX_DRM_SYNCOBJ_SURFACE_V1_ERROR_NO_RELEASE_POINT, "no release point");
  }
  if (ready.timeline == done.timeline && ready.value >= done.value) {
    return wrong(WP_LINUX_DRM_SYNCOBJ_SURFACE_V1_ERROR_CONFLICTING_POINTS,
                 "released before it is ready");
  }
  // Only this program is kept waiting.
  ready.wait();
  pending.buffer->releases.push_back(done);
  return true;
}

void init_sync(int fd) {
  card = fd;
  drm_get_cap cap{};
  cap.capability = DRM_CAP_SYNCOBJ_TIMELINE;
  if (ask(DRM_IOCTL_GET_CAP, &cap) != 0 || cap.value == 0) {
    close(card);
    card = -1;
    return;
  }
  wl_global_create(nest.display, &wp_linux_drm_syncobj_manager_v1_interface, 1, nullptr,
                   [](wl_client* client, void*, uint32_t, uint32_t id) {
                     wl_resource* made = wl_resource_create(
                         client, &wp_linux_drm_syncobj_manager_v1_interface, 1, id);
                     wl_resource_set_implementation(made, &manager_requests, nullptr,
                                                    nullptr);
                   });
}
