"""Writes an AltStore/SideStore source (apps.json) so SideStore can install and update Stark Smart."""
import json, os, sys, datetime

version, ipa = sys.argv[1], sys.argv[2]
repo = "Sabole023/stark-smart"
print(json.dumps({
    "name": "Stark Smart",
    "identifier": "vn.stark.smart.source",
    "subtitle": "Bật và điều khiển PC từ iPhone",
    "iconURL": f"https://raw.githubusercontent.com/{repo}/main/Shared/Assets.xcassets/AppIcon.appiconset/icon-1024.png",
    "website": f"https://github.com/{repo}",
    "apps": [{
        "name": "Stark Smart",
        "bundleIdentifier": "vn.stark.smart",
        "developerName": "Sabole023",
        "subtitle": "Bật / tắt PC từ xa",
        "localizedDescription": "Bật PC bằng Wake-on-LAN, cho ngủ, tắt, khởi động lại; widget một chạm.",
        "iconURL": f"https://raw.githubusercontent.com/{repo}/main/Shared/Assets.xcassets/AppIcon.appiconset/icon-1024.png",
        "tintColor": "7ED957",
        "versions": [{
            "version": version,
            "date": datetime.datetime.utcnow().strftime("%Y-%m-%dT%H:%M:%SZ"),
            "size": os.path.getsize(ipa),
            "downloadURL": f"https://github.com/{repo}/releases/download/v{version}/StarkSmart.ipa",
            "minOSVersion": "16.0",
            "localizedDescription": "Bản mới nhất từ GitHub.",
        }],
        "appPermissions": {"entitlements": ["com.apple.security.application-groups"], "privacy": {
            "NSLocalNetworkUsageDescription": "Nói chuyện với PC trong mạng nhà và gửi lệnh bật máy."}},
    }],
    "news": [],
}, ensure_ascii=False, indent=1))
