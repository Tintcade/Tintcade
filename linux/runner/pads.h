// What a controller reports, turned into the few things Tintcade is steered
// with. Reading the devices is in couch_mode.cc.
#ifndef TINTCADE_PADS_H_
#define TINTCADE_PADS_H_

#include <linux/input.h>

#include <map>
#include <string>
#include <utility>
#include <vector>

enum class PadKind { kXbox, kPlayStation, kNintendo };

inline const char* pad_kind_name(PadKind kind) {
  switch (kind) {
    case PadKind::kPlayStation:
      return "playstation";
    case PadKind::kNintendo:
      return "nintendo";
    default:
      return "xbox";
  }
}

inline PadKind pad_kind(int vendor) {
  if (vendor == 0x054c) return PadKind::kPlayStation;
  return vendor == 0x057e ? PadKind::kNintendo : PadKind::kXbox;
}

class PadState {
 public:
  explicit PadState(PadKind kind = PadKind::kXbox) : kind_(kind) {}

  PadKind kind() const { return kind_; }

  // The lowest and highest value of an axis.
  void set_range(int axis, int low, int high) { ranges_[axis] = {low, high}; }

  bool has_range(int axis) const { return ranges_.count(axis) != 0; }

  // Where an axis is, from -1 to 1.
  double part(int axis, int value) const {
    const auto range = ranges_.find(axis);
    if (range == ranges_.end() || range->second.second <= range->second.first) {
      return 0;
    }
    const int low = range->second.first, high = range->second.second;
    return 2.0 * (value - low) / (static_cast<double>(high) - low) - 1;
  }

  // Takes an event. Returns what was pressed by it, in order. A direction is
  // also in [direction] for as long as it is held.
  std::vector<std::string> feed(const input_event& event) {
    std::vector<std::string> pressed;
    if (event.type == EV_KEY) {
      if (event.value == 2) return pressed;
      const bool on = event.value != 0;
      switch (event.code) {
        case BTN_DPAD_UP:
          buttons_y_ = on ? -1 : 0;
          break;
        case BTN_DPAD_DOWN:
          buttons_y_ = on ? 1 : 0;
          break;
        case BTN_DPAD_LEFT:
          buttons_x_ = on ? -1 : 0;
          break;
        case BTN_DPAD_RIGHT:
          buttons_x_ = on ? 1 : 0;
          break;
        case BTN_TL2:
          trigger(0, on, &pressed);
          break;
        case BTN_TR2:
          trigger(1, on, &pressed);
          break;
        default:
          if (const char* name = on ? button(event.code) : nullptr) {
            pressed.push_back(name);
          }
      }
    } else if (event.type == EV_ABS) {
      switch (event.code) {
        case ABS_HAT0X:
          hat_x_ = sign(event.value);
          break;
        case ABS_HAT0Y:
          hat_y_ = sign(event.value);
          break;
        case ABS_X:
          stick_x_ = lean(ABS_X, event.value, stick_x_);
          break;
        case ABS_Y:
          stick_y_ = lean(ABS_Y, event.value, stick_y_);
          break;
        case ABS_Z:
        case ABS_RZ:
          // Without another right stick, these are one.
          if (ranges_.count(ABS_RX) != 0) {
            trigger(event.code == ABS_Z ? 0 : 1, half(event.code, event.value),
                    &pressed);
          }
          break;
        default:
          break;
      }
    } else {
      return pressed;
    }
    const std::string now = towards();
    if (now != direction_) {
      direction_ = now;
      if (!now.empty()) pressed.push_back(now);
    }
    return pressed;
  }

  // "up", "down", "left", "right" or nothing.
  const std::string& direction() const { return direction_; }

  void release() {
    triggers_[0] = triggers_[1] = false;
    hat_x_ = hat_y_ = buttons_x_ = buttons_y_ = stick_x_ = stick_y_ = 0;
    direction_.clear();
  }

 private:
  static int sign(int value) { return (value > 0) - (value < 0); }

  // It has to come back further than it went, so that it does not flicker.
  int lean(int axis, int value, int before) const {
    const double at = part(axis, value);
    const double enough = before == 0 ? .6 : .4;
    return at > enough ? 1 : at < -enough ? -1 : 0;
  }

  bool half(int axis, int value) const {
    return part(axis, value) > (triggers_[axis == ABS_Z ? 0 : 1] ? -.4 : 0);
  }

  // Some report a trigger both as a button and as an axis.
  void trigger(int side, bool on, std::vector<std::string>* pressed) {
    if (on && !triggers_[side]) pressed->push_back(side == 0 ? "l2" : "r2");
    triggers_[side] = on;
  }

  std::string towards() const {
    const int y = hat_y_ != 0 ? hat_y_ : buttons_y_ != 0 ? buttons_y_ : stick_y_;
    if (y != 0) return y < 0 ? "up" : "down";
    const int x = hat_x_ != 0 ? hat_x_ : buttons_x_ != 0 ? buttons_x_ : stick_x_;
    if (x != 0) return x < 0 ? "left" : "right";
    return "";
  }

  // "west" and "north" are where the button is. The driver for Xbox controllers
  // goes by the letter on it instead.
  const char* button(int code) const {
    const bool letters = kind_ == PadKind::kXbox;
    const bool swapped = kind_ == PadKind::kNintendo;
    switch (code) {
      case BTN_SOUTH:
        return swapped ? "back" : "accept";
      case BTN_EAST:
        return swapped ? "accept" : "back";
      case BTN_NORTH:
        return letters ? "west" : "north";
      case BTN_WEST:
        return letters ? "north" : "west";
      case BTN_TL:
        return "l1";
      case BTN_TR:
        return "r1";
      case BTN_START:
        return "menu";
      case BTN_SELECT:
        return "view";
      case BTN_MODE:
        return "guide";
      case BTN_BASE:
        return "quick";
      default:
        return nullptr;
    }
  }

  PadKind kind_;
  std::map<int, std::pair<int, int>> ranges_;
  bool triggers_[2] = {};
  int hat_x_ = 0, hat_y_ = 0;
  int buttons_x_ = 0, buttons_y_ = 0;
  int stick_x_ = 0, stick_y_ = 0;
  std::string direction_;
};

#endif  // TINTCADE_PADS_H_
