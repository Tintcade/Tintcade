#ifndef TINTCADE_OVERLAY_WORDS_H_
#define TINTCADE_OVERLAY_WORDS_H_

#include <string>
#include <unordered_map>
#include <vector>

// The language of the overlay. The texts in the code are English; Tintcade sends
// the others, and nothing for English.

// By the English text. A form for some numbers has the text, kForm and the name
// of the form as its key.
constexpr char kForm = '\x1f';
void set_words(const std::string& language,
               std::unordered_map<std::string, std::string> texts);

// [text] as the user reads it.
std::string tr(const std::string& text);
// A sentence with values in it: fill("Playing {0}", {name}). {s} is the English
// plural and goes by the first value. tool/l10n/extract.py looks for these, so
// the sentence has to be there as a whole.
std::string fill(const char* text, const std::vector<std::string>& values);

// What a widget shows. Any text is translated on its way here, except for raw(),
// which is for what people, games and programs are called or wrote.
struct Words {
  Words(const char* english) : text(tr(english)) {}         // NOLINT
  Words(const std::string& english) : text(tr(english)) {}  // NOLINT
  struct AsItIs {};
  Words(AsItIs, std::string own) : text(std::move(own)) {}

  bool empty() const { return text.empty(); }

  std::string text;
};
inline Words raw(std::string text) { return Words({}, std::move(text)); }

#endif  // TINTCADE_OVERLAY_WORDS_H_
