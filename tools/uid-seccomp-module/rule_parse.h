// SPDX-License-Identifier: Apache-2.0
#pragma once

#include <algorithm>
#include <cstdint>
#include <string_view>
#include <vector>

namespace uid_filter {

struct ParsedRule {
    bool active = false;
    bool hide_others = false;
    // false: merge a static ESRCH rule (no seccomp listener).
    // true: keep the companion/user-notification path.
    bool listener = false;
    std::vector<uint32_t> uids;
};

// "*" hides every other app; otherwise a comma-separated list of app ids in
// the caller's user range. Returns false when the list is malformed.
inline bool parse_targets(std::string_view text, uint32_t self,
                          std::vector<uint32_t>& uids, bool& hide_others) {
    if (text == "*") { hide_others = true; return true; }
    if (text.empty()) return false;
    const uint32_t base = self / 100000 * 100000;
    size_t begin = 0;
    for (;;) {
        const size_t end = text.find(',', begin);
        const std::string_view field = text.substr(begin,
            end == std::string_view::npos ? std::string_view::npos : end - begin);
        if (field.size() != 5) return false;
        uint32_t app = 0;
        for (const char c : field) {
            if (c < '0' || c > '9') return false;
            app = app * 10 + uint32_t(c - '0');
        }
        if (app < 10000 || app > 19999) return false;
        const uint32_t uid = base + app;
        if (uid != self) uids.push_back(uid);
        if (uids.size() > 4096) return false;
        if (end == std::string_view::npos) break;
        begin = end + 1;
    }
    std::sort(uids.begin(), uids.end());
    uids.erase(std::unique(uids.begin(), uids.end()), uids.end());
    return uids.size() <= 1024;
}

// The line for one package inside the module's active configuration:
//
//   enabled=1
//   listener=0                    (optional; default 0, no listener)
//   com.example.caller|10010,10011
//   com.example.legacy            (older config: hide every other app)
//
inline ParsedRule find_rule(std::string_view content, std::string_view package, uint32_t self) {
    ParsedRule rule;
    size_t position = 0;
    const auto next_line = [&](std::string_view& line) {
        if (position >= content.size()) return false;
        const size_t end = content.find('\n', position);
        line = content.substr(position,
            end == std::string_view::npos ? std::string_view::npos : end - position);
        position = end == std::string_view::npos ? content.size() : end + 1;
        if (!line.empty() && line.back() == '\r') line.remove_suffix(1);
        return true;
    };

    std::string_view line;
    if (!next_line(line) || line != "enabled=1") return rule;
    while (next_line(line)) {
        if (line == "listener=0") { rule.listener = false; continue; }
        if (line == "listener=1") { rule.listener = true; continue; }
        const auto bar = line.find('|');
        if (bar == std::string_view::npos) {
            if (line == package) { rule.active = true; rule.hide_others = true; break; }
            continue;
        }
        if (line.substr(0, bar) != package) continue;
        if (!parse_targets(line.substr(bar + 1), self, rule.uids, rule.hide_others)) continue;
        rule.active = rule.hide_others || !rule.uids.empty();
        break;
    }
    return rule;
}

} // namespace uid_filter