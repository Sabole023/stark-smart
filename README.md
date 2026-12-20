# Stark Smart

Bật và điều khiển PC Windows từ **iPhone** và **Mac** (SwiftUI). Anh em với app Android *Stark Link*.

- Bật PC bằng Wake-on-LAN · cho ngủ · tắt · khởi động lại
- Widget một chạm (iPhone, Mac) · thanh menu trên Mac
- Kết nối mã hoá tới chương trình trên PC (ghim chứng chỉ), cùng chương trình PC với Stark Link

## Cài trên iPhone (miễn phí, SideStore)
1. Cài SideStore theo hướng dẫn chính thức (sidestore.io) — cần máy tính một lần để ghép nối.
2. Trong SideStore: **Sources → +** → dán
   `https://github.com/Sabole023/stark-smart/releases/latest/download/source.json`
   rồi cài **Stark Smart**. (Hoặc tải `StarkSmart.ipa` ở trang Releases rồi mở bằng SideStore.)
3. SideStore tự gia hạn app mỗi 7 ngày (Apple ID miễn phí).

## Cài trên Mac
1. Tải `StarkSmart-Mac.zip` ở trang Releases, giải nén, kéo **Stark Smart** vào **Applications**.
2. Lần đầu mở: nếu macOS chặn, vào **Cài đặt hệ thống → Quyền riêng tư & Bảo mật → Vẫn mở**.
3. Widget: chuột phải màn hình nền → Sửa tiện ích → Stark Smart.

## Chương trình trên PC Windows
Tải `StarkSmart-PC-Windows.zip` ở trang Releases, giải nén, chạy `CAI DAT.bat` (chọn Yes). Chương trình bật sẵn Wake-on-LAN cho card mạng và tắt Fast Startup; trong BIOS cần tắt ErP và bật "Resume by PCI-E / LAN".

## Ghép nối
Trên PC chạy `MA GHEP NOI.bat` (chương trình PC của Stark Link) để lấy mã, nhập địa chỉ PC + mã trong app.

## Build
GitHub Actions (macOS) tạo `.ipa` chưa ký cho SideStore và bản Mac ký tại chỗ. Dự án Xcode được tạo bằng XcodeGen (`project.yml`).
