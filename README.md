# Kindle Deck

[English](README.en.md) | Tiếng Việt

Biến một chiếc Kindle đã jailbreak thành màn hình phụ cho máy tính Linux: xem giờ, thời tiết, CPU, RAM, đĩa, bài đang phát, và bấm nút để điều khiển máy tính qua Wi-Fi.

![Mẫu Đồng hồ lớn](docs/images/clock-landscape.png)

Dự án gồm hai phần:

- `kindledeck.koplugin`: plugin KOReader, vẽ màn hình và gửi lệnh khi bạn chạm nút.
- `host`: dịch vụ Python chạy trên máy tính, chỉ dùng thư viện chuẩn.

## Các mẫu giao diện

Có bảy mẫu, mỗi mẫu có bản ngang và bản dọc. Hình dưới đây do chính code của plugin vẽ ra trên máy tính bằng `tools/preview.lua`, với dữ liệu mẫu.

| Mẫu | Ngang | Dọc |
|---|---|---|
| **Kết hợp**<br>Đủ thông tin và sáu nút | <img src="docs/images/combined-landscape.png" width="400" alt="Mẫu Kết hợp, ngang"> | <img src="docs/images/combined-portrait.png" width="225" alt="Mẫu Kết hợp, dọc"> |
| **Đồng hồ lớn**<br>Đọc được giờ từ xa | <img src="docs/images/clock-landscape.png" width="400" alt="Mẫu Đồng hồ lớn, ngang"> | <img src="docs/images/clock-portrait.png" width="225" alt="Mẫu Đồng hồ lớn, dọc"> |
| **Stream Deck**<br>Đủ mười nút | <img src="docs/images/deck-landscape.png" width="400" alt="Mẫu Stream Deck, ngang"> | <img src="docs/images/deck-portrait.png" width="225" alt="Mẫu Stream Deck, dọc"> |
| **Trình phát nhạc**<br>Nút phát và âm lượng lớn | <img src="docs/images/music-landscape.png" width="400" alt="Mẫu Trình phát nhạc, ngang"> | <img src="docs/images/music-portrait.png" width="225" alt="Mẫu Trình phát nhạc, dọc"> |
| **Thời tiết**<br>Có dự báo ba ngày | <img src="docs/images/weather-landscape.png" width="400" alt="Mẫu Thời tiết, ngang"> | <img src="docs/images/weather-portrait.png" width="225" alt="Mẫu Thời tiết, dọc"> |
| **Tương phản đen**<br>Số liệu dạng thanh | <img src="docs/images/dark-landscape.png" width="400" alt="Mẫu Tương phản đen, ngang"> | <img src="docs/images/dark-portrait.png" width="225" alt="Mẫu Tương phản đen, dọc"> |
| **Bảng agent**<br>Agent nào đang chờ bạn | <img src="docs/images/agents-landscape.png" width="400" alt="Mẫu Bảng agent, ngang"> | <img src="docs/images/agents-portrait.png" width="225" alt="Mẫu Bảng agent, dọc"> |

### Đổi mẫu, xoay màn hình

Màn hình không có nút đổi mẫu riêng. **Chạm vào giờ** ở bất kỳ mẫu nào để mở menu:

![Chạm vào giờ, rồi chọn mẫu trong menu](docs/images/change-layout.png)

1. Chạm vào giờ.
2. Chọn một trong bảy mẫu. Dấu ● chỉ mẫu đang dùng. "Xoay" đổi giữa ngang và dọc, "Thoát" đóng Kindle Deck.

Plugin nhớ mẫu và hướng cho lần mở sau. Bạn cũng đổi được mẫu từ máy tính, trong [trang tùy chỉnh nút](#tự-chọn-nút).

## Tự chọn nút

Mở `http://127.0.0.1:8771` trên máy tính để sửa các nút. Trang này chỉ mở được trên chính máy tính đó.

![Trang tùy chỉnh nút](docs/images/editor.png)

Mỗi nút làm được một trong bốn việc: điều khiển máy (âm lượng, nhạc, workspace, khóa máy…), mở ứng dụng, mở trang web, hoặc chạy một lệnh. Bạn đặt tên, chọn biểu tượng và kéo thả để đổi chỗ. Sau khi bấm "Lưu", Kindle tự cập nhật trong khoảng 30 giây, và trang báo khi Kindle đã nhận.

Mỗi mẫu có bộ nút riêng. Chọn mẫu ở hàng trên cùng rồi sửa nút của mẫu đó. Nếu Kindle đang hiện mẫu khác, bấm "Hiện mẫu này trên Kindle": Kindle tự chuyển trong khoảng 30 giây.

Có 240 biểu tượng, gồm robot, AI và logo của các ứng dụng quen thuộc. Danh sách chức năng, ứng dụng và biểu tượng đều có ô tìm kiếm, gõ có dấu hay không dấu đều được.

- Mẫu Stream Deck có tối đa 10 nút, các mẫu khác có tối đa 6 nút. Mẫu Bảng agent không có nút.
- Mẫu Kết hợp chỉ hiện tên nút. Ba nút lớn của mẫu Trình phát nhạc chỉ hiện biểu tượng.

Lệnh chạy trực tiếp, không qua shell, nên các ký hiệu như `|`, `>` và `&&` không có tác dụng. Nếu cần chúng, bạn viết một script rồi cho nút chạy script đó. Danh sách nút được lưu ở `~/.config/kindle-deck/buttons.json`.

## Bảng agent

Mẫu này hiện các agent viết code đang chạy trong terminal Tern, chia thành ba nhóm: "Chờ bạn", "Đang làm" và "Xong". Số trên thanh đen là tổng số agent của nhóm, bên dưới có tối đa ba thẻ khi màn hình ngang và hai thẻ khi màn hình dọc. Chạm vào một thẻ để mở agent đó trên máy tính.

- Claude Code, Codex và OpenCode được nhận ra, kể cả khi chạy trên máy khác mà cửa sổ Tern đang nối tới. Agent chạy ngoài Tern không hiện.
- Kindle chỉ nhận tên việc, tên thư mục, loại agent và trạng thái, không nhận nội dung trò chuyện.
- Thông tin có thể chậm tối đa khoảng 30 giây. Thời gian trên thẻ tính từ lúc agent đổi trạng thái, và để trống nếu dịch vụ khởi động sau lúc đó.
- Bảng dùng trạng thái mà Tern báo. Khi một agent tự làm tiếp sau một việc chạy nền mà bạn không nhắn gì, Tern vẫn báo là đã xong.
- OpenCode chỉ có "Đang làm" và "Xong", vì Tern không báo khi nó chờ bạn trả lời.

## Bản phác thảo

Bản phác thảo HTML ban đầu nằm ở `docs/mock-combined.html` và `docs/mock-layouts.html`.

## Yêu cầu

- Kindle đã jailbreak, màn hình 600 × 800, có KOReader. Dự án được viết cho Kindle Basic 3 (KT4) và KOReader v2026.07.1. Các mẫu có số đo cố định, nên màn hình cỡ khác sẽ không khớp.
- Máy tính chạy [Omarchy](https://omarchy.org) (Hyprland), Python 3.10 trở lên. Trên bản Linux khác, bạn sửa các lệnh trong `COMMANDS` ở `host/server.py`.
- Hai máy cùng một mạng Wi-Fi.

## Cài đặt

Trong các lệnh dưới đây, `192.168.1.10` là địa chỉ của máy tính và `192.168.1.20` là địa chỉ của Kindle. Bạn thay bằng địa chỉ thật, và nên đặt IP cố định cho cả hai trong router.

### 1. Máy tính

Tải dự án về thư mục nhà, rồi tạo mã truy cập:

```sh
git clone https://github.com/tungnguyentu/kindle-deck.git ~/kindle-deck
mkdir -p ~/.config/kindle-deck
(umask 077; python3 -c 'import secrets; print(secrets.token_urlsafe(32))' > ~/.config/kindle-deck/token)
```

Chép file dịch vụ mẫu, sửa `--bind` thành địa chỉ của máy tính, rồi bật dịch vụ:

```sh
mkdir -p ~/.config/systemd/user
cp ~/kindle-deck/systemd/kindle-deck.service ~/.config/systemd/user/
nano ~/.config/systemd/user/kindle-deck.service
systemctl --user daemon-reload
systemctl --user enable --now kindle-deck
```

Nếu máy tính dùng `ufw`, mở cổng cho riêng Kindle:

```sh
sudo ufw allow from 192.168.1.20 to any port 8770 proto tcp
```

### 2. Kindle

Tạo file `config.lua` có địa chỉ máy tính và mã truy cập. File này chứa mã bí mật và đã có trong `.gitignore`.

```sh
(umask 077; printf 'return {\n    base_url = "http://192.168.1.10:8770",\n    token = "%s",\n}\n' \
    "$(cat ~/.config/kindle-deck/token)" > ~/.config/kindle-deck/config.lua)
```

Thoát KOReader, cắm Kindle qua USB, rồi chép plugin và `config.lua` vào:

```sh
cp -r ~/kindle-deck/kindledeck.koplugin /run/media/$USER/Kindle/koreader/plugins/
cp ~/.config/kindle-deck/config.lua /run/media/$USER/Kindle/koreader/plugins/kindledeck.koplugin/
```

Ngắt Kindle an toàn, mở lại KOReader, vào menu "More tools" và chọn "Kindle Deck".

### 3. Cập nhật qua Wi-Fi (không bắt buộc)

Tạo một khóa SSH riêng và chép khóa công khai vào Kindle khi còn cắm USB:

```sh
ssh-keygen -t ed25519 -N '' -f ~/.ssh/kindle_deck_ed25519
mkdir -p /run/media/$USER/Kindle/koreader/settings/SSH
cat ~/.ssh/kindle_deck_ed25519.pub >> /run/media/$USER/Kindle/koreader/settings/SSH/authorized_keys
echo 192.168.1.20 > ~/.config/kindle-deck/kindle-ip
```

Trong KOReader, vào "Network", "SSH server", bật "Login with key only" rồi bật máy chủ. Từ đó, lệnh sau chạy kiểm tra và chép bản mới. Lệnh này cần `luajit`. Sau khi chép, bạn mở lại KOReader.

```sh
~/kindle-deck/deploy.sh
```

Bản trước được giữ ở `/mnt/us/kindledeck-previous` trên Kindle.

## Bảo mật và dữ liệu gửi ra ngoài

- Dịch vụ chỉ nhận địa chỉ nội bộ và yêu cầu mã truy cập ở mọi lần gọi.
- Kindle chỉ gửi mã của nút. Máy tính đối chiếu với danh sách nút bạn đã lưu và không chạy qua shell. Kindle không thấy và không sửa được lệnh.
- Trang tùy chỉnh nút chỉ nghe ở `127.0.0.1` và từ chối yêu cầu từ trang web khác. Trang không có mật khẩu, nên mọi chương trình và tài khoản trên máy tính đều mở được. Nếu dùng chung máy với người khác, hãy bỏ `--editor-port` khỏi file dịch vụ khi sửa nút xong.
- Kết nối là HTTP không mã hóa, nên chỉ dùng trong mạng bạn tin tưởng.
- Khi có `--weather`, máy tính lấy vị trí từ `geo.omarchy.org`, hoặc dùng địa điểm bạn đã đặt trong widget thời tiết của Omarchy. Nó gửi tọa độ đó đến Open-Meteo mỗi 15 phút. Bỏ `--weather` để tắt.

## Phát triển

```sh
(cd host && python3 -m unittest)
(cd kindledeck.koplugin && luajit test_logic.lua)
luajit tools/preview.lua clock landscape /tmp/clock.png
```

Lệnh cuối vẽ một mẫu ra ảnh PNG. Lệnh này cần Pillow, `rsvg-convert` và font Noto Sans. Số đo của các mẫu nằm trong `kindledeck.koplugin/kindledeck_layouts.lua`. Sau khi sửa file đó, chạy `luajit tools/export_layouts.lua > host/layouts.json` để trang tùy chỉnh nút vẽ đúng.

Phần lớn biểu tượng lấy từ [Tabler Icons](https://tabler.io/icons), giấy phép MIT (`kindledeck.koplugin/icons/LICENSE-tabler-icons`). Logo thuộc về chủ sở hữu của chúng. Để thêm biểu tượng, đặt file SVG 24x24 vào `kindledeck.koplugin/icons/`, thêm một dòng vào `host/icons.json`, rồi chạy `./deploy.sh`.
