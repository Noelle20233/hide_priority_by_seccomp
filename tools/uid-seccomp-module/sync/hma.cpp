// SPDX-License-Identifier: Apache-2.0
#include "hma.h"

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <ctime>
#include <fstream>
#include <sstream>
#include <string_view>

#include "json.h"
#include "presets_data.h"

namespace hma_sync {
namespace {

constexpr std::string_view kHmaPackage = "org.frknkrc44.hma_oss";
constexpr std::string_view kGms = "com.google.android.gms";
constexpr std::string_view kGsf = "com.google.android.gsf";
constexpr std::string_view kVending = "com.android.vending";
// HMA-OSS RiskyPackageUtils.explicitlyIgnoredPackages: treated as connected
// to GMS even before its scan finds the manifest entries.
constexpr std::string_view kAlwaysGmsConnected = "com.anydesk.anydeskandroid";
constexpr size_t kMaxFile = 16u << 20;

bool read_file(const std::string& path, std::string& out, std::string& error) {
    std::ifstream file(path, std::ios::binary);
    if (!file) {
        error = "cannot read " + path;
        return false;
    }
    file.seekg(0, std::ios::end);
    const std::streamoff size = file.tellg();
    if (size < 0 || size > std::streamoff(kMaxFile)) {
        error = "file too large: " + path;
        return false;
    }
    file.seekg(0, std::ios::beg);
    out.resize(size_t(size));
    if (size && !file.read(out.data(), size)) {
        error = "cannot read " + path;
        return false;
    }
    return true;
}

void read_string_set(const mini_json::Value* value, std::set<std::string, std::less<>>& out) {
    if (!value || !value->is_array()) return;
    for (const auto& item : value->array)
        if (item.is_string()) out.insert(item.text);
}

void read_string_list(const mini_json::Value* value, std::vector<std::string>& out) {
    if (!value || !value->is_array()) return;
    for (const auto& item : value->array)
        if (item.is_string()) out.push_back(item.text);
}

bool in_should_not_hide(const std::string& value) {
    const auto& names = hma_oss::packages_should_not_hide();
    return std::find(names.begin(), names.end(), value) != names.end();
}

bool gms_ignored(const Presets& presets, std::string_view caller, std::string_view target) {
    return (caller == kGms || caller == kGsf) &&
           (presets.gms_connected.count(target) > 0 || target == kAlwaysGmsConnected);
}

bool in_template(const Config& config, const CallerRule& rule, const std::string& target) {
    for (const auto& name : rule.templates) {
        const auto found = config.templates.find(name);
        if (found != config.templates.end() && found->second.count(target) > 0) return true;
    }
    return false;
}

bool in_preset(const Presets& presets, const CallerRule& rule, const std::string& target) {
    for (const auto& name : rule.presets) {
        const auto found = presets.members.find(name);
        if (found != presets.members.end() && found->second.count(target) > 0) return true;
    }
    return false;
}

bool hides(const Config& config, const Presets& presets, const Packages& packages,
           const std::string& caller, const CallerRule& rule, const std::string& target) {
    if (caller == target) return false;
    if (caller == kHmaPackage) return false;
    if (in_should_not_hide(caller) || in_should_not_hide(target)) return false;

    if (rule.extra.count(target) > 0) return !rule.use_whitelist;
    if (rule.extra_opposite.count(target) > 0) return rule.use_whitelist;

    if (in_template(config, rule, target))
        return !gms_ignored(presets, caller, target) && !rule.use_whitelist;

    if (config.ignored_for_presets.count(target) == 0 && in_preset(presets, rule, target)) {
        // A Play Store caller is treated as GMS for this exception.
        const std::string_view probe = caller == kVending ? kGms : std::string_view(caller);
        return !gms_ignored(presets, probe, target);
    }

    if (rule.use_whitelist) {
        const auto found = packages.find(target);
        if (rule.exclude_system_apps && found != packages.end() && found->second.system)
            return false;
    }
    return rule.use_whitelist;
}

bool is_app_id(uint32_t app_id) {
    return app_id >= 10000 && app_id <= 19999;
}

void add_missing(const Config& config, const Presets& presets,
                 std::set<std::string, std::less<>>& out) {
    for (const auto& [caller, rule] : config.scope) {
        (void)caller;
        for (const auto& name : rule.presets)
            if (presets.cached_names.count(name) == 0) out.insert(name);
    }
}

} // namespace

bool load_config(const std::string& path, Config& config, std::string& error) {
    std::string text;
    if (!read_file(path, text, error)) return false;
    mini_json::Value root;
    if (!mini_json::parse(text, root) || !root.is_object()) {
        error = "invalid HMA-OSS config JSON";
        return false;
    }
    if (const auto* scope = root.find("scope"); scope && scope->is_object()) {
        for (const auto& [caller, value] : scope->object) {
            if (!value.is_object()) continue;
            CallerRule rule;
            if (const auto* flag = value.find("useWhitelist")) rule.use_whitelist = flag->as_bool(false);
            if (const auto* flag = value.find("excludeSystemApps")) rule.exclude_system_apps = flag->as_bool(true);
            read_string_set(value.find("extraAppList"), rule.extra);
            read_string_set(value.find("extraOppositeAppList"), rule.extra_opposite);
            read_string_list(value.find("applyTemplates"), rule.templates);
            read_string_list(value.find("applyPresets"), rule.presets);
            config.scope.emplace(caller, std::move(rule));
        }
    }
    if (const auto* templates = root.find("templates"); templates && templates->is_object()) {
        for (const auto& [name, value] : templates->object) {
            std::set<std::string, std::less<>> apps;
            if (value.is_object()) read_string_set(value.find("appList"), apps);
            config.templates.emplace(name, std::move(apps));
        }
    }
    read_string_set(root.find("ignoredPackagesForPresets"), config.ignored_for_presets);
    return true;
}

bool load_presets(const std::string& path, Presets& presets, std::string& error) {
    for (const auto& [name, names] : hma_oss::exact_presets())
        presets.members[name].insert(names.begin(), names.end());

    if (path.empty()) return true;
    std::string text;
    if (!read_file(path, text, error)) {
        error.clear();
        return true; // Exact lists still work without the cache.
    }
    mini_json::Value root;
    if (!mini_json::parse(text, root) || !root.is_object()) {
        error.clear();
        return true;
    }
    presets.cache_found = true;
    presets.cache_path = path;
    if (const auto* cache = root.find("cache"); cache && cache->is_object()) {
        for (const auto& [name, value] : cache->object) {
            std::set<std::string, std::less<>> names;
            read_string_set(&value, names);
            presets.members[name].insert(names.begin(), names.end());
            presets.cached_names.insert(name);
        }
    }
    read_string_set(root.find("riskyPackageCache"), presets.gms_connected);
    return true;
}

bool load_packages(const std::string& all_path, const std::string& system_path,
                   Packages& packages, std::string& error) {
    std::string text;
    if (!read_file(all_path, text, error)) return false;
    std::istringstream lines(text);
    std::string line;
    while (std::getline(lines, line)) {
        const auto prefix = line.find("package:");
        if (prefix == std::string::npos) continue;
        const size_t begin = prefix + 8;
        const size_t end = line.find_first_of(" \t", begin);
        if (end == begin) continue;
        const std::string name = line.substr(begin, end == std::string::npos ? std::string::npos : end - begin);
        if (name.empty()) continue;
        Package info;
        const auto uid = line.find("uid:", end == std::string::npos ? begin : end);
        if (uid != std::string::npos) {
            char* parsed = nullptr;
            const unsigned long value = std::strtoul(line.c_str() + uid + 4, &parsed, 10);
            if (parsed != line.c_str() + uid + 4)
                info.app_id = uint32_t(value % 100000);
        }
        packages.emplace(name, info);
    }
    if (packages.empty()) {
        error = "package list is empty";
        return false;
    }

    std::set<std::string, std::less<>> system;
    std::string system_text;
    if (!system_path.empty() && read_file(system_path, system_text, error)) {
        std::istringstream system_lines(system_text);
        while (std::getline(system_lines, line)) {
            const auto prefix = line.find("package:");
            if (prefix == std::string::npos) continue;
            const size_t begin = prefix + 8;
            const size_t end = line.find_first_of(" \t", begin);
            system.insert(line.substr(begin, end == std::string::npos ? std::string::npos : end - begin));
        }
    }
    error.clear();
    for (auto& [name, info] : packages) info.system = system.count(name) > 0;
    return true;
}

SyncResult build(const Config& config, const Presets& presets, const Packages& packages) {
    SyncResult result;
    result.ok = true;
    result.config_text = "enabled=1\n";

    std::set<std::string, std::less<>> missing;
    add_missing(config, presets, missing);
    result.missing_presets.assign(missing.begin(), missing.end());
    if (!presets.cache_found) result.warnings.push_back("preset_cache_missing");

    for (const auto& [caller, rule] : config.scope) {
        const auto caller_pkg = packages.find(caller);
        if (caller_pkg == packages.end()) {
            result.skipped_callers.emplace_back(caller, "not installed");
            continue;
        }
        if (!is_app_id(caller_pkg->second.app_id)) {
            result.skipped_callers.emplace_back(caller, "not an app uid");
            continue;
        }
        std::set<uint32_t> targets;
        for (const auto& [target, info] : packages) {
            if (target == caller) continue;
            if (!is_app_id(info.app_id)) {
                if (hides(config, presets, packages, caller, rule, target))
                    ++result.skipped_targets;
                continue;
            }
            if (info.app_id == caller_pkg->second.app_id) continue;
            if (hides(config, presets, packages, caller, rule, target))
                targets.insert(info.app_id);
        }
        if (targets.empty()) continue;

        result.callers.push_back({caller, caller_pkg->second.app_id, targets.size()});
        result.rules += targets.size();
        result.config_text += caller;
        result.config_text += '|';
        bool first = true;
        for (const uint32_t app_id : targets) {
            if (!first) result.config_text += ',';
            first = false;
            char buffer[8];
            std::snprintf(buffer, sizeof(buffer), "%u", app_id);
            result.config_text += buffer;
        }
        result.config_text += '\n';

        for (const uint32_t app_id : targets) {
            char line[24];
            std::snprintf(line, sizeof(line), "%u %u\n",
                          caller_pkg->second.app_id, app_id);
            result.lkm_text += line;
        }
    }
    return result;
}

std::string report_json(const SyncResult& result, const Presets& presets) {
    std::string out;
    out.reserve(result.config_text.size() / 2 + 512);
    out += "{\"ok\":";
    out += result.ok ? "true" : "false";
    if (!result.ok) {
        out += ",\"error\":\"";
        out += mini_json::escape(result.error);
        out += "\"}";
        return out;
    }
    char buffer[64];
    std::snprintf(buffer, sizeof(buffer), ",\"generated\":%lld", static_cast<long long>(std::time(nullptr)));
    out += buffer;
    out += ",\"source\":\"";
    out += mini_json::escape(result.source);
    out += "\",\"system_source\":\"";
    out += mini_json::escape(result.system_source);
    out += "\",\"preset_cache\":\"";
    out += mini_json::escape(presets.cache_path);
    out += "\",\"preset_cache_found\":";
    out += presets.cache_found ? "true" : "false";
    out += ",\"callers\":[";
    for (size_t i = 0; i < result.callers.size(); ++i) {
        if (i) out += ',';
        const auto& caller = result.callers[i];
        out += "{\"package\":\"";
        out += mini_json::escape(caller.package);
        std::snprintf(buffer, sizeof(buffer), "\",\"app_id\":%u,\"targets\":%zu}", caller.app_id, caller.targets);
        out += buffer;
    }
    std::snprintf(buffer, sizeof(buffer), "],\"rules\":%zu,\"skipped_targets\":%zu", result.rules,
                  result.skipped_targets);
    out += buffer;
    out += ",\"skipped_callers\":[";
    for (size_t i = 0; i < result.skipped_callers.size(); ++i) {
        if (i) out += ',';
        out += "{\"package\":\"";
        out += mini_json::escape(result.skipped_callers[i].first);
        out += "\",\"reason\":\"";
        out += mini_json::escape(result.skipped_callers[i].second);
        out += "\"}";
    }
    out += "],\"missing_presets\":[";
    for (size_t i = 0; i < result.missing_presets.size(); ++i) {
        if (i) out += ',';
        out += '"';
        out += mini_json::escape(result.missing_presets[i]);
        out += '"';
    }
    out += "],\"warnings\":[";
    for (size_t i = 0; i < result.warnings.size(); ++i) {
        if (i) out += ',';
        out += '"';
        out += mini_json::escape(result.warnings[i]);
        out += '"';
    }
    out += "]}";
    return out;
}

bool list_targets(const Config& config, const Presets& presets, const Packages& packages,
                  const std::string& caller, std::string& json, std::string& error) {
    const auto rule = config.scope.find(caller);
    if (rule == config.scope.end()) {
        error = "caller is not in the HMA-OSS scope";
        return false;
    }
    const auto caller_pkg = packages.find(caller);
    if (caller_pkg == packages.end()) {
        error = "caller is not installed";
        return false;
    }

    std::vector<std::pair<std::string, uint32_t>> targets;
    for (const auto& [target, info] : packages) {
        if (target == caller || !is_app_id(info.app_id)) continue;
        if (info.app_id == caller_pkg->second.app_id) continue;
        if (hides(config, presets, packages, caller, rule->second, target))
            targets.emplace_back(target, info.app_id);
    }
    std::sort(targets.begin(), targets.end());

    json = "{\"caller\":\"";
    json += mini_json::escape(caller);
    json += "\",\"targets\":[";
    char buffer[32];
    for (size_t i = 0; i < targets.size(); ++i) {
        if (i) json += ',';
        json += "{\"package\":\"";
        json += mini_json::escape(targets[i].first);
        std::snprintf(buffer, sizeof(buffer), "\",\"app_id\":%u}", targets[i].second);
        json += buffer;
    }
    json += "]}";
    return true;
}

} // namespace hma_sync