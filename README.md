# neonode — agent node của NeoPanel

Bản build sẵn của **neonode** (agent chạy trên VPS node / relay của NeoPanel) và lệnh cài một dòng.
Repo này không chứa mã nguồn.

## Cài đặt

Chạy bằng **root** trên VPS mới (Ubuntu / Debian / CentOS / Alma / Rocky có systemd, CPU amd64 hoặc arm64):

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/AZZ-vopp/neonode/main/install.sh)
```

Script sẽ hỏi lệnh cài. Trên panel, vào **Node** (hoặc **Relay**) → **Lệnh cài**, sao chép cả dòng rồi dán vào.
Bấm Enter nếu muốn nhập từng mục: loại máy (node / relay), địa chỉ panel, mã cài, core, tên miền.

Cài một dòng, không hỏi (lấy phần sau `install.sh)` trong lệnh cài của panel):

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/AZZ-vopp/neonode/main/install.sh) node --panel https://panel.cua-ban.com --code MA_CAI --core xray
```

| Tham số | Ý nghĩa |
|---|---|
| `node` / `relay` | Node VPN, hoặc máy chuyển tiếp (relay) |
| `--panel URL` | Địa chỉ panel, dạng `https://…` |
| `--code MA` | Mã cài lấy từ panel: dùng **1 lần**, hết hạn sau **1 giờ** |
| `--core` | `xray`, `xray-neo`, `singbox` hoặc `sing-box-neo`. Chọn đúng core đã đặt cho node trên panel |
| `--domain ten.mien` | Xin chứng chỉ Let's Encrypt cho node (cần trỏ DNS về VPS và mở cổng 80). Bỏ trống thì dùng chứng chỉ tự ký |
| `--replace-xrayr` | Máy đang chạy XrayR / V2bX: dừng chúng trước khi cài, file cấu hình được giữ nguyên |

Script làm những việc sau:
- Tải agent từ [Releases](https://github.com/AZZ-vopp/neonode/releases/latest) và kiểm SHA-256.
- Cài Xray / sing-box / realm bản chính thức, đúng phiên bản đã ghim, cũng có kiểm SHA-256.
- Bật BBR.
- Tạo dịch vụ systemd `neonode`.

Bản `xray-neo` / `sing-box-neo` được tải từ chính panel của bạn.

## Quản lý: lệnh `neo`

Gõ `neo` để mở menu, hoặc dùng lệnh trực tiếp:

| Lệnh | Việc |
|---|---|
| `neo` | Menu |
| `neo status` | Trạng thái agent, core, realm |
| `neo restart` / `neo stop` / `neo start` | Khởi động lại / dừng / bật agent và core |
| `neo log` | Log agent (Ctrl+C để thoát) |
| `neo core-log` | Log core |
| `neo update` | Cập nhật agent lên bản mới nhất trên GitHub (kiểm SHA-256, giữ bản cũ ở `/usr/local/bin/neonode.old`) |
| `neo reinstall` | Cài lại hoặc chuyển máy sang node khác (hỏi lệnh cài mới) |
| `neo uninstall` | Gỡ neonode (hỏi có gỡ luôn Xray / sing-box không) |
| `neo version` | Phiên bản agent |

Panel cũng tự đẩy bản agent mới qua nút **Cập nhật agent**.

## Gỡ cài đặt

```bash
neo uninstall
```

Không còn lệnh `neo` thì chạy:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/AZZ-vopp/neonode/main/install.sh) uninstall --cores
```

Bỏ `--cores` nếu muốn giữ lại Xray / sing-box.

## Vị trí file

| File | Nội dung |
|---|---|
| `/usr/local/bin/neonode` | Agent |
| `/usr/local/bin/neo` | Lệnh quản lý |
| `/etc/neonode/env` | Địa chỉ panel + token agent (quyền 0600, không in ra màn hình) |
| `/etc/neonode/source` | Nguồn cài, dùng cho `neo update` / `neo reinstall` |
| `/usr/local/etc/xray/config.json`, `/etc/sing-box/config.json` | Cấu hình core, do agent ghi theo panel |
| `/etc/realm/config.toml` | Cấu hình chuyển tiếp |

Nhớ mở các cổng của node trên firewall / security group của nhà cung cấp VPS.
