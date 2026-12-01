// SPDX-License-Identifier: Apache-2.0
#include <cstdio>
#include <cstring>
#include <fstream>
#include <string>
#include <string_view>

#include "hma.h"

namespace {

constexpr std::string_view kVersion = "1.1";

void usage() {
    std::fprintf(stderr,
                 "usage:\n"
                 "  sync-tool --config PATH [--preset-cache PATH] --packages PATH "
                 "[--system PATH] --out PATH --report PATH [--lkm-out PATH]\n"
                 "  sync-tool --config PATH [--preset-cache PATH] --packages PATH "
                 "[--system PATH] --list CALLER\n"
                 "  sync-tool --version\n");
}

bool write_file(const std::string& path, const std::string& text) {
    std::ofstream file(path, std::ios::binary | std::ios::trunc);
    if (!file) return false;
    file.write(text.data(), std::streamsize(text.size()));
    return bool(file);
}

} // namespace

int main(int argc, char** argv) {
    std::string config_path;
    std::string cache_path;
    std::string packages_path;
    std::string system_path;
    std::string out_path;
    std::string report_path;
    std::string lkm_path;
    std::string list_caller;
    std::string system_source;

    for (int i = 1; i < argc; ++i) {
        const std::string_view arg = argv[i];
        const bool has_value = i + 1 < argc;
        if (arg == "--version") {
            std::printf("sync-tool %.*s\n", int(kVersion.size()), kVersion.data());
            return 0;
        } else if (arg == "--config" && has_value) {
            config_path = argv[++i];
        } else if (arg == "--preset-cache" && has_value) {
            cache_path = argv[++i];
        } else if (arg == "--packages" && has_value) {
            packages_path = argv[++i];
        } else if (arg == "--system" && has_value) {
            system_path = argv[++i];
        } else if (arg == "--out" && has_value) {
            out_path = argv[++i];
        } else if (arg == "--report" && has_value) {
            report_path = argv[++i];
        } else if (arg == "--lkm-out" && has_value) {
            lkm_path = argv[++i];
        } else if (arg == "--system-source" && has_value) {
            system_source = argv[++i];
        } else if (arg == "--list" && has_value) {
            list_caller = argv[++i];
        } else {
            usage();
            return 2;
        }
    }

    hma_sync::Config config;
    hma_sync::Presets presets;
    hma_sync::Packages packages;
    std::string error;

    if (config_path.empty() || packages_path.empty()) {
        usage();
        return 2;
    }

    hma_sync::SyncResult result;
    result.source = config_path;
    auto fail = [&](const std::string& reason) {
        result.ok = false;
        result.error = reason;
        if (!report_path.empty()) write_file(report_path, hma_sync::report_json(result, presets));
        std::printf("%s\n", hma_sync::report_json(result, presets).c_str());
        return 1;
    };

    if (!hma_sync::load_config(config_path, config, error)) return fail(error);
    if (!hma_sync::load_presets(cache_path, presets, error)) return fail(error);
    if (!hma_sync::load_packages(packages_path, system_path, packages, error)) return fail(error);

    if (!list_caller.empty()) {
        std::string json;
        if (!hma_sync::list_targets(config, presets, packages, list_caller, json, error))
            return fail(error);
        std::printf("%s\n", json.c_str());
        return 0;
    }

    result = hma_sync::build(config, presets, packages);
    result.source = config_path;
    result.system_source = system_source;
    const std::string report = hma_sync::report_json(result, presets);
    if (!out_path.empty() && !write_file(out_path, result.config_text)) return fail("cannot write " + out_path);
    if (!lkm_path.empty() && !write_file(lkm_path, result.lkm_text)) return fail("cannot write " + lkm_path);
    if (!report_path.empty() && !write_file(report_path, report)) return fail("cannot write " + report_path);
    std::printf("%s\n", report.c_str());
    return 0;
}