#include "overlay_words.h"

#include <cstdlib>

static std::string spoken;
static std::unordered_map<std::string, std::string> words;

void set_words(const std::string& language,
               std::unordered_map<std::string, std::string> texts) {
  spoken = language;
  words = std::move(texts);
}

std::string tr(const std::string& text) {
  if (words.empty()) return text;
  const auto found = words.find(text);
  return found == words.end() ? text : found->second;
}

// The same as pluralForm in lib/l10n/l10n.dart.
static const char* plural_form(long n) {
  if (spoken == "ru") {
    const long ten = n % 10, hundred = n % 100;
    if (ten == 1 && hundred != 11) return "one";
    if (ten >= 2 && ten <= 4 && (hundred < 12 || hundred > 14)) return "few";
    return "many";
  }
  if (spoken == "fr" || spoken == "pt-BR") return n < 2 ? "one" : "other";
  return n == 1 ? "one" : "other";
}

std::string fill(const char* text, const std::vector<std::string>& values) {
  std::string sentence = text;
  if (!words.empty()) {
    auto found = words.end();
    for (const std::string& value : values) {
      char* end = nullptr;
      const long number = std::strtol(value.c_str(), &end, 10);
      if (end == value.c_str() || *end != '\0') continue;
      found = words.find(sentence + kForm + plural_form(std::labs(number)));
      break;
    }
    if (found == words.end()) found = words.find(sentence);
    if (found != words.end()) sentence = found->second;
  }
  std::string out;
  size_t at = 0;
  while (at < sentence.size()) {
    const size_t open = sentence.find('{', at);
    const size_t close =
        open == std::string::npos ? open : sentence.find('}', open);
    if (close == std::string::npos) break;
    out.append(sentence, at, open - at);
    const std::string hole = sentence.substr(open + 1, close - open - 1);
    char* end = nullptr;
    const size_t index = std::strtoul(hole.c_str(), &end, 10);
    if (hole == "s") {
      if (!values.empty() && values[0] != "1") out += 's';
    } else if (end != hole.c_str() && index < values.size()) {
      out += *end == '!' ? tr(values[index]) : values[index];
    }
    at = close + 1;
  }
  out.append(sentence, at, std::string::npos);
  return out;
}
