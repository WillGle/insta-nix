# Kế hoạch chuyển laptop NixOS từ Hyprland sang Sway

**Mục tiêu.** Sway gốc là phiên duy nhất trong thế hệ desktop mới và là mặc định của SDDM. Giữ màn hình đăng nhập Astronaut, Weston và hình nền đăng nhập hiện tại. Thế hệ Hyprland vẫn dùng được từ boot menu.

**Thiết kế.** NixOS sở hữu gói Sway, mục phiên SDDM, portal và systemd session target. Home Manager triển khai một cấu hình Sway và các helper cho người dùng. Dùng lại stack Rofi, Waybar và Matugen theo kế hoạch port riêng tại `/home/will/goal.md`.

## Làm trước trong khi phiên Hyprland vẫn chạy

- [ ] **Ghi hiện trạng và đường quay lại.** Chỉ đọc thế hệ và mục boot Hyprland, commit, hash `flake.lock`, cấu hình SDDM và thông số màn hình. Xác nhận lại thế hệ `1051` ở thời điểm bắt đầu. Dùng kết quả để đối chiếu ở mục 5–6.
- [ ] **Tách checkout thử và thống nhất file dùng chung.** Ghi commit gốc và dùng checkout riêng cho phần Sway. Thống nhất với agent Rofi/Waybar trước khi ghép `sway/config`, `modules/desktop/session.nix` và phần dọn `~/.config/sway/config`. Mỗi file có một người ghép.
- [ ] **Dựng bản Sway nền trong checkout thử.** Cấu hình Sway 1.12 và XWayland, chọn Sway làm phiên mặc định trong bản build, giữ SDDM Astronaut, Weston và hình nền. Đánh giá portal GTK/wlr, PAM cho `swaylock` và `sway-session.target`. Làm phần này độc lập với revision Rofi Hub đang được port. Xem mục 1.
- [ ] **Port cấu hình quản lý cửa sổ và input.** Đặt `eDP-1` scale `1.5`, workspace 1–5, focus, floating, thao tác chuột, cử chỉ và phím âm lượng/độ sáng. Port helper xoay màn và bật/tắt touchpad. Kiểm tra cú pháp và dùng dữ liệu IPC/XDG thử cho các helper. Xem mục 2.
- [ ] **Build và kiểm tra tĩnh.** Chạy flake check, build `--no-link`, validate cấu hình đã render bằng binary Sway đã build, rồi so cấu hình SDDM sinh ra với bản đang chạy. Chạy build nặng lúc máy rảnh hoặc giới hạn job nếu cần. Ghi rõ phạm vi kiểm tra của bản nền để chạy lại bước build và validate sau khi ghép Rofi/Waybar.

Giai đoạn này chỉ đọc phiên hiện tại, sửa checkout thử và build vào Nix store. Để Home Manager activation, đổi system profile, restart dịch vụ, đăng xuất/reboot và các bài kiểm tra Sway thật sang mục 6 sau khi ghép Rofi/Waybar. Bản dùng hằng ngày vẫn chuyển thẳng sang Sway mặc định.

## Khảo sát đã xác minh

- Host flake là `laptop`. Đầu vào hiện tại cho Sway 1.12, Waybar 0.15.0 và xdg-desktop-portal-wlr 0.8.2. Thử đánh giá bằng `extendModules` cho thấy NixOS có thể đăng ký duy nhất phiên `sway`, giữ nguyên giá trị theme và compositor SDDM, cấp PAM cho `swaylock` và cấu hình portal mặc định cho Sway. Đây là đánh giá tùy chọn, chưa build hoặc khởi chạy phiên.
- Phiên đang chạy dùng thế hệ 1051, NixOS `26.05.20261124.5b31ff9`. Checkout hiện đánh giá thành `26.05.20261129.9aa1957` và đã có thay đổi pin/package từ trước. Bản build chuyển phiên cần ghi rõ phần chênh này khi so closure với hệ đang chạy.
- `eDP-1` đang chạy `3072×1920 @ 60 Hz`, scale `1.5`, transform thường. SDDM đang dùng Weston và Astronaut. `/var/lib/sddm-wallpaper/background.jpg` tồn tại và được seed một lần từ file người dùng.
- `modules/system/maintenance/home.nix` vẫn có bước dọn có thể xóa `~/.config/sway/config` trên máy chưa có file đánh dấu. Bỏ đúng hai tham chiếu đến Sway trong bước dọn khi tạo chủ sở hữu mới.
- Tài liệu Sway 1.12 có fractional scale, nhưng nêu giới hạn độ nét XWayland. Danh sách lệnh output không có `mirror`. Portal wlr cung cấp Screenshot và ScreenCast. Khả năng chia sẻ đúng loại nguồn cần thử trong ứng dụng thật. [Sway output 1.12](https://github.com/swaywm/sway/blob/1.12/sway/sway-output.5.scd) · [Portal wlr 0.8.2](https://github.com/emersion/xdg-desktop-portal-wlr/blob/v0.8.2/README.md)

## 1. Phiên đăng nhập, portal và vòng đời dịch vụ

**Nguồn:** `modules/desktop/default.nix`, `modules/desktop/home.nix`, `modules/desktop/packages.nix`, `modules/desktop/session.nix`, `modules/system/maintenance/home.nix`, module Sway mới tại `modules/desktop/sway/default.nix`.

- [ ] Bật `programs.sway.enable` và XWayland, bỏ `programs.hyprland.enable`, đặt `services.displayManager.defaultSession = "sway"`. Giữ khối `sddm` và `system.activationScripts.sddmWallpaper`. So `Theme.Current`, `Wayland.CompositorCommand` và cấu hình nền greeter giữa hai thế hệ.
- [ ] Gỡ backend Hyprland và cấu hình ưu tiên Hyprland khỏi `xdg.portal`. Bỏ `wlr.enable = false` để module Sway kích hoạt wlr. Dùng cấu hình portal của module Sway, GTK mặc định và wlr cho Screenshot/ScreenCast. Giữ luồng GTK Wallpaper hiện có. Rà danh sách package mặc định của module Sway để chỉ giữ tool cần, gồm `swaylock`, cùng các công cụ desktop đã được khai báo.
- [ ] Giữ NixOS sở hữu `sway-session.target`; Home Manager sở hữu file XDG `sway/config`. Dùng một đường khởi tạo trong config mới để nhập các biến có mặt, gồm `SWAYSOCK`, `WAYLAND_DISPLAY`, `DISPLAY` khi có và `XDG_CURRENT_DESKTOP`, vào D-Bus/systemd trước khi start target. Nếu dùng helper của repo để bảo đảm thứ tự import/start, bỏ include khởi tạo mặc định của NixOS và tắt phần khởi tạo trùng từ Home Manager. Dùng kết thúc kết nối IPC để dừng target và kiểm tra lifecycle của `graphical-session.target` khi logout. Giữ các biến app cần ở đúng lớp session, lấy giá trị cursor từ theme hiện tại.
- [ ] Chuyển Fcitx5, Polkit, Dunst, Udiskie, Blueman, Cliphist và watcher GTK Wallpaper sang lifecycle Sway. Giữ một owner cho mỗi unit. Giữ package/addon Fcitx5, profile người dùng và biến IM hiện tại. Xác minh Screen Time do module Rofi Hub quản lý nhận đúng môi trường qua `graphical-session.target`. Waybar dùng target Sway theo phần tích hợp do agent kia thực hiện.
- [ ] Kiểm tra phiên mới trong cấu hình đã đánh giá, PAM `swaylock`, lựa chọn portal và các đơn vị user. Sau đăng nhập thử, xác nhận app nhận đúng tên phiên và các unit ngừng khi logout, rồi đăng nhập lại để bắt lỗi môi trường cũ hoặc daemon trùng.

## 2. Cấu hình Sway và helper màn hình, input

**Nguồn:** `modules/desktop/sway/assets/config` và các helper cạnh đó. Dùng `modules/desktop/hyprland/assets/hyprland.conf` làm bảng đối chiếu, cùng các helper `monitor-setup`, `rotate_select.sh`, `toggle_touchpad.sh` và `toggle_waybar.sh`.

- [ ] Đặt output laptop ở `3072x1920@60Hz`, scale `1.5`, vị trí `0 0`. Dùng layout tiling mặc định của Sway. Giữ `Mod4`, workspace 1–5, chuyển cửa sổ sang workspace, focus bằng các phím hiện tại, kéo/resize bằng chuột, và phím terminal, Yazi, đóng cửa sổ, floating, logout, âm lượng và độ sáng. Giữ gap 1/2 và viền 1 px. Animation, bo góc và viền gradient sẽ mất khi dùng Sway gốc.
- [ ] Giữ tap-to-click, tắt natural scroll và disable-while-typing như cấu hình hiện tại. Dùng `bindgesture swipe:3:left/right` với hướng workspace kiểm tra theo thao tác thực tế. Dùng `for_window` để float và center các hộp thoại Blueman/Polkit, đối chiếu `app_id` và XWayland class trên máy.
- [ ] Giữ `Super+P` và Rofi menu `monitor-setup`. Dùng `swaymsg -t get_outputs` để lấy mode và hình chữ nhật logic đã tính scale/transform. Tính vị trí extend từ output tham chiếu, kiểm tra phản hồi JSON của IPC và chặn tắt output cuối cùng. Giữ extend, standalone và enable/disable. Bỏ lựa chọn Mirror khỏi menu Sway lần đầu để tránh báo thành công giả. Nếu chiếu gương là nhu cầu thực tế, cần xác minh giải pháp riêng trước khi coi chức năng đó đã tương đương.
- [ ] Giữ phím xoay và interface `--all` / `--set 0|1|2|3` của helper. Ánh xạ `0–3` sang `normal/90/180/270`, giữ vòng `0 → 90 → 270 → 0`. Chọn output focus hoặc tất cả output đang bật. Chỉ gửi thay đổi transform để giữ mode, scale và vị trí.
- [ ] Giữ `Super+F8` và `XF86TouchpadToggle`. Lấy đúng touchpad từ `swaymsg -t get_inputs`; dùng `input <identifier> events enabled|disabled`. Ghi trạng thái vào fragment Sway riêng trong XDG state, dùng cập nhật nguyên tử. Giữ hành vi khóa qua reload và mở lại ở lần đăng nhập mới. Thử với cả chuột ngoài.
- [ ] Dùng lại screenshot và screen-rec cùng các lệnh hiện tại. Chuyển phần wrapper/package sang vị trí còn được import. Bàn giao các nhóm phím Rofi, chế độ đổi cửa sổ và thao tác thanh cho agent port để ghép vào cùng một file cấu hình Sway.

## 3. Hình nền, khóa và theme

**Nguồn:** `modules/desktop/theme/home.nix`, `modules/desktop/theme/scripts/`, `modules/desktop/theme/templates/`, `modules/desktop/session.nix`.

- [ ] Giữ `wallpaper pick`, `wallpaper set`, GTK Wallpaper portal và file trạng thái `wallpaper.path`. Dùng một user service `swaybg` theo phiên Sway, với ảnh được chọn hoặc fallback hiện có. Khi cập nhật ảnh thành công thì làm mới service trong phiên đang chạy. Chọn service làm owner hình nền desktop; config Sway dùng cùng quy ước và tránh khởi chạy thêm wallpaper qua `output … bg`.
- [ ] Dùng `swaylock` phía sau launcher `~/.local/bin/theme-lock` và giữ `Super+L`. Render config khóa từ theme hiện có hoặc dùng màu fallback phù hợp. Dùng PAM do module NixOS cung cấp. Thử khóa, nhập sai, nhập đúng, khóa lại và thử với màn ngoài. Giữ hình nền đăng nhập SDDM ở đường dẫn riêng.
- [ ] Thay các đầu ra Hyprland trong generator, seed và danh sách kiểm tra stamp bằng đầu ra Sway cần dùng. Giữ các đầu ra `rofi.rasi`, `waybar.css`, `palette.json`, `dunstrc` và màu Neovim. Nếu cần cập nhật màu viền Sway lúc đổi ảnh, áp dụng phần màu qua IPC và giữ fragment sẽ đọc khi reload. Thử đổi nền, đăng xuất/đăng nhập và kiểm tra theme Rofi/Waybar cùng wallpaper desktop. Giữ dữ liệu Hyprland cũ để rollback.

## 4. Tích hợp với phần Rofi và Waybar đang port

- [ ] Chốt một người sửa `sway/config` và một người sửa lifecycle trong `session.nix`. Phần WM cung cấp config chính, target, biến phiên, helper và cliphist watcher. Phần port Rofi/Waybar cung cấp hoặc kiểm tra nhóm binding Rofi, widget `sway/workspaces`, Keybinds, Screen Time và hành vi `Alt+Tab`. Ghép cả hai vào bản build đầu tiên dự kiến dùng hằng ngày. Giữ cấu hình Rofi, Waybar và dữ liệu người dùng theo `~/goal.md`.
- [ ] Kiểm tra các tham chiếu Hyprland còn lại sau khi ghép. Gỡ package và hook cũ khỏi cấu hình Sway khi hết consumer. Xóa file nguồn cũ chỉ trong phạm vi migration và khi đủ điều kiện theo change policy. Dùng thế hệ NixOS đã ghi để rollback thay vì giữ hai phiên trong cấu hình đích.
- [ ] Chạy đối chiếu hành vi ở scale 1.5. Mở launcher, Clipboard, Network, Screen Time, đổi cửa sổ Wayland/XWayland, mở Calendar/Atomic Tasks/Keybinds từ Waybar. Kiểm tra app Qt/Electron, nhập tiếng Việt trên app dùng hằng ngày và mở hộp thoại Polkit. Thử một màn ngoài, ghi hình/chụp vùng và thử chia sẻ màn qua ứng dụng thật. Ghi riêng khả năng chia sẻ cửa sổ và GlobalShortcuts nếu luồng hiện tại có dùng.

## 5. Đóng băng nguồn và tái lập bản build

- [ ] Ghi lại thế hệ Hyprland đang chạy và mục boot còn truy cập được. Kiểm tra `git status`, diff và staged diff trước khi chạm vào repo. Sau khi ghép phần Rofi/Waybar, lấy một revision Git xác định chứa đủ file cấu hình và `flake.lock`. Ghi revision NixOS, SHA-256 của lockfile, revision Rofi Hub, host `laptop` và phiên bản Nix. Giữ lockfile hiện tại trong phần chuyển WM. Nếu cần pin Rofi Hub mới, chỉ đưa thay đổi input đã thống nhất vào revision cuối và kiểm tra lại trên revision đó.
- [ ] Dùng cùng một URL flake cố định cho check, build và kích hoạt. Bản dùng hằng ngày phải dùng đầu vào đã pin trong lockfile. Chạy lại lệnh build từ một checkout sạch hoặc môi trường làm việc khác và đối chiếu đường dẫn hệ thống. Trùng đường dẫn xác nhận Nix chọn cùng đầu ra từ nguồn đã ghi. Phép kiểm này có thể dùng cache.

```bash
cd /etc/nixos
git diff --check
sway_rev="$(git rev-parse HEAD)"
sway_flake="git+file:///etc/nixos?rev=$sway_rev"
git show "$sway_rev:flake.lock" | sha256sum
nix flake check --no-build --no-write-lock-file "$sway_flake"
nix build "$sway_flake#nixosConfigurations.laptop.config.system.build.toplevel" \
  --no-link --no-write-lock-file --print-out-paths
```

- [ ] So closure đã build với `/run/current-system` bằng `nix store diff-closures` và so cấu hình SDDM sinh ra. Đích phải có `DefaultSession=sway.desktop`, cùng theme, Weston và ảnh nền đăng nhập. Rà các thay đổi sẵn có của flake/package vì lần kích hoạt áp dụng toàn bộ thế hệ laptop.
- [ ] Dùng binary Sway từ bản build để chạy `sway --validate --config <config-da-render>`. Kiểm tra config và cơ chế seed với XDG config/state thử ở hai trường hợp. Lần đầu chưa có file sinh sẵn, wallpaper/theme dùng được fallback. Lần sau đã có theme, wallpaper và dữ liệu từ Hyprland, các file cần dùng được giữ hoặc chuyển đúng. Lặp lại bước khởi tạo trên dữ liệu thử và xác nhận kết quả ổn định. Thử trường hợp file đánh dấu dọn cũ chưa tồn tại để xác nhận nó không xóa config Sway mới.

## 6. Kích hoạt, kiểm tra ổn định và quay lại

- [ ] Lưu công việc, chọn thời điểm reboot và chạy `sudo nixos-rebuild boot --flake "$sway_flake#laptop" --no-write-lock-file` với URL đã build. Trước khi reboot, xác nhận system profile trỏ đúng store path đã ghi và thế hệ Hyprland có trong boot menu. Sau reboot, xác nhận `readlink -f /run/current-system` khớp và SDDM đưa vào Sway theo mặc định.
- [ ] Chạy các kiểm tra dưới đây trong phiên thật. Với mỗi dòng, ghi thế hệ, thao tác, kết quả và journal liên quan. Các quy trình kiểm tra cú pháp và build ở mục 5 được ghi riêng.

| Tình huống | Kết quả cần xác nhận |
|---|---|
| Đăng nhập, logout, đăng nhập lại | Astronaut và hình nền đăng nhập đúng. `SWAYSOCK` và `WAYLAND_DISPLAY` đúng phiên. Waybar, Fcitx5, Screen Time và watcher clipboard mỗi loại chỉ chạy một lần. Sau logout, dịch vụ gắn với phiên đã dừng. |
| Reload cấu hình hai lần và đổi hình nền | Waybar, clipboard và Fcitx5 tiếp tục hoạt động. Không sinh daemon trùng. Bố cục màn, phím tắt và trạng thái khóa touchpad giữ đúng theo thiết kế. Đổi wallpaper cập nhật desktop và theme theo cùng ảnh. |
| Khóa, suspend, resume | Swaylock phủ các output đang dùng. Kiểm tra suspend từ màn hình đã khóa. Sau resume, mở khóa được, màn hình và input phục hồi, các app vẫn chạy và Screen Time nhận lại focus. |
| Cắm/rút màn ngoài hai lần | Màn laptop trở lại mode và scale đã đặt khi rút màn ngoài. Waybar/cursor vẫn dùng được. Thử extend, xoay về mặc định và mở lại nguồn chia sẻ màn hình sau thay đổi output. |
| Luồng dùng hằng ngày | Bảng thao tác ở mục 2–4 chạy được, gồm đổi cửa sổ Wayland/XWayland, dán lịch sử, nhập tiếng Việt, và các nút Rofi trên Waybar. Dữ liệu cũ của Atomic Tasks và Screen Time vẫn đọc được. |
| Quay lại Hyprland | Chọn thế hệ cũ đã ghi, hiện là 1051, trong boot menu và xác nhận đăng nhập cùng các thao tác thiết yếu. Khi diễn tập xong, boot lại đúng store path của Sway đã kiểm tra. |

- [ ] Giữ thế hệ Hyprland và bản sao dữ liệu liên quan đến hết lượt dùng thông thường đầu tiên. Nếu không vào được desktop, không khóa/mở khóa được, hoặc một luồng thiết yếu chưa hoạt động, quay lại thế hệ Hyprland và ghi lỗi theo tình huống trong bảng. Với phiên Sway chạy được, đối chiếu `swaymsg -t get_outputs`, `swaymsg -t get_inputs` và journal của Waybar, clipboard, Screen Time, Fcitx5 và portal. Chỉ đánh dấu ổn định sau khi các tình huống đã chạy thực tế, không có lỗi lặp làm gián đoạn công việc và rollback đã thử.

**Trạng thái:** khảo sát và đánh giá thử tùy chọn đã xong. Build, kích hoạt, kiểm tra runtime và kết quả port Rofi/Waybar là các bước triển khai sau.
