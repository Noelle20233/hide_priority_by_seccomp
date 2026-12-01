// SPDX-License-Identifier: Apache-2.0
#pragma once

#include <cstdint>
#include <map>
#include <set>
#include <string>
#include <vector>

namespace hma_sync {

struct Package {
    uint32_t app_id = 0;
    bool system = false;
};

using Packages = std::map<std::string, Package, std::less<>>;

struct CallerRule {
    bool use_whitelist = false;
    bool exclude_system_apps = true;
    std::set<std::string, std::less<>> extra;
    std::set<std::string, std::less<>> extra_opposite;
    std::vector<std::string> templates;
    std::vector<std::string> presets;
};

struct Config {
    std::map<std::string, CallerRule, std::less<>> scope;
    std::map<std::string, std::set<std::string, std::less<>>, std::less<>> templates;
    std::set<std::string, std::less<>> ignored_for_presets;
};

struct Presets {
    // Exact entries shipped with the module plus the scanned membership HMA-OSS
    // exported into preset_cache_v2.json.
    std::map<std::string, std::set<std::string, std::less<>>, std::less<>> members;
    std::set<std::string, std::less<>> cached_names;
    std::set<std::string, std::less<>> gms_connected;
    bool cache_found = false;
    std::string cache_path;
};

struct SyncResult {
    struct Caller {
        std::string package;
        uint32_t app_id = 0;
        size_t targets = 0;
    };

    bool ok = false;
    std::string error;
    std::string source;
    std::string system_source;
    std::string config_text;
    // Plain "callerAppId targetAppId" lines for the GPL-2.0-only fgetpriority
    // LKM. No package names or HMA data cross this boundary.
    std::string lkm_text;
    std::vector<Caller> callers;
    std::vector<std::pair<std::string, std::string>> skipped_callers;
    size_t rules = 0;
    size_t skipped_targets = 0;
    std::vector<std::string> missing_presets;
    std::vector<std::string> warnings;
};

bool load_config(const std::string& path, Config& config, std::string& error);
bool load_presets(const std::string& path, Presets& presets, std::string& error);
bool load_packages(const std::string& all_path, const std::string& system_path,
                   Packages& packages, std::string& error);

SyncResult build(const Config& config, const Presets& presets, const Packages& packages);

std::string report_json(const SyncResult& result, const Presets& presets);
bool list_targets(const Config& config, const Presets& presets, const Packages& packages,
                  const std::string& caller, std::string& json, std::string& error);

} // namespace hma_sync