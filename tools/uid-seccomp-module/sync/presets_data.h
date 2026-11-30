// SPDX-License-Identifier: AGPL-3.0-only
// Package-name data extracted from HMA-OSS commit 9094d7db1682b680947e468c72d760e3334304ce (2026-11-18),
// https://github.com/frknkrc44/HMA-OSS (AGPL-3.0). Only the package name lists are reproduced here;
// no HMA-OSS code is included. The selection itself is HMA-OSS project data.
#pragma once

#include <map>
#include <string>
#include <vector>

namespace hma_oss {

inline const std::map<std::string, std::vector<std::string>, std::less<>>& exact_presets() {
    static const std::map<std::string, std::vector<std::string>, std::less<>> presets{
        {"accessibility_apps", {}},
        {"custom_rom", {"io.chaldeaprjkt.gamespace", "powersaver.pro"}},
        {"detector_apps", {"by.sheerboy.femboydetector", "com.AndroLua", "com.ahmed.security_tester", "com.androidfung.drminfo", "com.anycheck.app", "com.atominvention.rootchecker", "com.byxiaorun.detector", "com.detect.mt", "com.joeykrim.rootcheck", "com.juanma0511.rootdetector", "com.kikyps.crackme", "com.kimchangyoun.rootbeerFresh.sample", "com.longz.detector", "com.rem01gaming.disclosure", "com.reveny.nativecheck", "com.suisho.rc", "com.zhenxi.hunter", "icu.nullptr.applistdetector", "icu.nullptr.nativetest", "id.my.pjm.qbcd_okr_dvii", "io.github.huskydg.memorydetector", "io.github.rabehx.securify", "io.github.vvb2060.mahoshojo", "io.liankong.riskdetector", "luna.safe.luna", "org.akanework.checker", "org.matrix.demo", "wu.Zygisk.Detector"}},
        {"root_apps", {"at.or.at.plugoffairplane", "be.mygod.vpnhotspot", "ca.mudar.fairphone.peaceofmind", "ccc71.st.cpu", "com.bartixxx.opflashcontrol", "com.byyoung.setting", "com.corphish.nightlight.generic", "com.emanuelef.remote_capture", "com.fox2code.mmm", "com.franco.kernel", "com.garyodernichts.downgrader", "com.gitlab.giwiniswut.rwremount", "com.hijacker", "com.html6405.boefflakernelconfig", "com.jhc.detach", "com.js.nowakelock", "com.lybxlpsv.kernelmanager", "com.machiav3lli.backup", "com.mayank.rucky", "com.mrsep.ttlchanger", "com.omarea.vtools", "com.paget96.lsandroid", "com.rk.taskmanager", "com.rve.rvkernelmanager", "com.simo.fhook", "com.slash.batterychargelimit", "com.softwarebakery.drivedroid", "com.sunilpaulmathew.debloater", "com.tester.wpswpatester", "com.tortel.syslog", "com.umang96.radon", "com.valhalla.thor", "com.zinaro.cachecleanerwidget", "de.buttercookie.simbadroid", "de.srlabs.snoopsnitch", "de.tu_darmstadt.seemoo.nexmon", "eu.roggstar.getmitokens", "eu.roggstar.luigithehunter.batterycalibrate", "flar2.exkernelmanager", "id.kuato.diskhealth", "id.xms.xtrakernelmanager", "io.github.a13e300.ksuwebui", "io.github.domi04151309.powerapp", "io.github.saeeddev94.pixelnr", "james.dsp", "mattecarra.accapp", "me.itejo443.bindhosts", "me.jsonet.jshook", "me.twrp.twrpapp", "org.adaway", "org.csploit.android", "org.nuntius35.wrongpinshutdown", "remote.hid.keyboard.client", "ru.evgeniy.dpitunnel", "ru.nsu.bobrofon.easysshfs", "simple.reboot.com", "su.sniff.cepter", "tk.giesecke.phoenix", "ua.polodarb.gmsflags", "ua.polodarb.gmsflags.reborn", "web1n.stopapp", "whid.usb.injector", "x1125io.initdlight"}},
        {"shizuku_dhizuku", {"com.rosan.dhizuku"}},
        {"sus_apps", {"berserker.android.apps.sshdroid", "cm.aptoide.pt", "com.amaze.filemanager", "com.anydesk.anydeskandroid", "com.carriez.flutter_hbb", "com.ceco.gravitybox.unlocker", "com.devolutions.remotedesktopmanager", "com.happymod.apk", "com.iamaner.oneclickfreeze", "com.lonelycatgames.Xplore", "com.pd.pdhelper", "com.reveny.vbmetafix.service", "com.shamanland.privatescreenshots", "com.speedsoftware.rootexplorer", "me.zhanghai.android.files", "org.connectbot", "org.fossify.filemanager"}},
        {"xposed", {"org.frknkrc44.hma_oss"}},
    };
    return presets;
}

inline const std::vector<std::string>& packages_should_not_hide() {
    static const std::vector<std::string> names{
        "android",
        "android.media",
        "android.uid.system",
        "android.uid.shell",
        "android.uid.systemui",
        "com.android.permissioncontroller",
        "com.android.providers.downloads",
        "com.android.providers.downloads.ui",
        "com.android.providers.media",
        "com.android.providers.media.module",
        "com.android.providers.settings",
        "com.google.android.providers.media.module",
        "com.google.android.permissioncontroller",
        "com.miui.securitycenter",
    };
    return names;
}

} // namespace hma_oss
