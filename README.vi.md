# Hi75C Pro cho Mac

**Ứng dụng macOS cho bàn phím cơ LEOBOG Hi75C Pro.** Đổi đèn, xem pin, xem bàn phím đang ở chế độ
hệ điều hành nào và chỉnh cài đặt của bàn phím ngay trong một cửa sổ, không cần nhớ phím tắt Fn nào.

![macOS 26](https://img.shields.io/badge/macOS-26-black) ![Swift 6.2](https://img.shields.io/badge/Swift-6.2-orange) ![Phiên bản 0.16.0](https://img.shields.io/badge/phi%C3%AAn%20b%E1%BA%A3n-0.16.0-blue) ![Giấy phép MIT](https://img.shields.io/badge/gi%E1%BA%A5y%20ph%C3%A9p-MIT-green) ![Không chính thức](https://img.shields.io/badge/LEOBOG-kh%C3%B4ng%20ch%C3%ADnh%20th%E1%BB%A9c-lightgrey)

[English](README.md) · **Tiếng Việt**

![Thẻ Đèn: hình bàn phím theo màu đang chọn, kèm độ sáng, màu và danh sách hiệu ứng](docs/screenshots/lighting-vi.png)

> Đây là dự án độc lập, không chính thức. LEOBOG không làm ra và không hỗ trợ ứng dụng này. Cách
> điều khiển được đo trên một chiếc bàn phím; hãy đọc mục [An toàn](#an-toàn) trước khi dùng cho
> bàn phím của bạn.

## Vì sao có ứng dụng này

Hi75C Pro được chỉnh hoàn toàn bằng phím tắt Fn: 17 hiệu ứng đèn nằm trên một phím, độ sáng và tốc
độ nằm ở các phím mũi tên, màu ở một phím khác, rồi chế độ Mac, Windows, Android, iOS và ba kênh
Bluetooth. Phần mềm máy tính của hãng dành cho Windows. Trên Mac, mỗi lần muốn chỉnh lại phải mở hướng
dẫn ra dò.

Ứng dụng này gom tất cả vào một cửa sổ, có tiếng Việt và tiếng Anh.

## Ứng dụng làm được gì

| | |
| --- | --- |
| **Đèn** | Đủ 17 hiệu ứng có tên, độ sáng, tốc độ và tám ô màu, hiện ngay trên hình bàn phím. Mỗi ô màu có thể đặt màu riêng của bạn (qua dây). |
| **Không cần cắm dây** | Đổi được đèn qua đầu thu 2.4G và qua Bluetooth. |
| **Nhìn là biết** | Đang nối bằng gì, pin còn bao nhiêu, bàn phím đang ở chế độ Mac, Windows, Android hay iOS. |
| **Cài đặt bàn phím** | Hẹn giờ ngủ và chức năng của núm xoay. Độ chống dội phím mới chỉ xem được, chưa đổi được. |
| **Sao lưu** | Trước mỗi lần ghi qua dây, cài đặt cũ được lưu trên máy Mac. Bản gốc được giữ mãi; bản nào cũng khôi phục được. |
| **Thanh menu, nếu bạn muốn** | Lúc đầu tắt. Bật lên thì đóng cửa sổ vẫn còn biểu tượng để xem pin, đổi hiệu ứng và độ sáng; ứng dụng cũng có thể nhờ macOS mở khi đăng nhập. |
| **Tra phím tắt** | Bản đồ mọi phím tắt Fn, có ô tìm: chọn việc cần làm thì các phím sáng lên, hoặc bấm một phím để xem nó làm gì. |
| **Hướng dẫn cài đặt** | Lần đầu mở, ứng dụng dẫn từng bước: nối bàn phím, đo, sao lưu và cấp một quyền macOS mà ứng dụng cần. |

### Đổi đèn qua Bluetooth

![Thẻ Đèn khi nối Bluetooth, có mức pin và dòng báo bàn phím đã xác nhận đủ mười gói](docs/screenshots/bluetooth-en.png)

### Cài đặt bàn phím, công tắc không dây và sao lưu

| | |
| --- | --- |
| ![Hẹn giờ ngủ, núm xoay và chống dội phím](docs/screenshots/keyboard-en.png) | ![Mục Không dây và danh sách bản sao lưu](docs/screenshots/wireless-backups-en.png) |

### Tra phím tắt và hướng dẫn cài đặt

| | |
| --- | --- |
| ![Bản đồ bàn phím với chức năng Fn của từng phím và danh sách việc cần làm](docs/screenshots/shortcuts-en.png) | ![Hướng dẫn cài đặt ở bước đo bàn phím](docs/screenshots/setup-en.png) |

Ảnh chụp từ bản mô phỏng trên trình duyệt của chính trang mà ứng dụng hiển thị, nên góc trên ghi
"mô phỏng" ở chỗ ứng dụng thật ghi số phiên bản. Mọi màn hình đều có tiếng Việt.

## Kết nối nào làm được gì

| Kết nối | Đọc | Đổi |
| --- | --- | --- |
| Dây USB-C | tất cả | đèn, màu tự đặt, hẹn giờ ngủ, núm xoay; sao lưu và khôi phục |
| Đầu thu 2.4G | tất cả, pin | đèn: hiệu ứng, độ sáng, tốc độ, ô màu |
| Bluetooth | pin, một phần cài đặt | đèn: hiệu ứng, độ sáng, tốc độ, ô màu |

Chưa hỗ trợ: màu từng phím, gán lại phím, macro, cập nhật firmware. Hiệu ứng 18 (chế độ game) chỉ
chọn được qua dây.

## An toàn

Với dòng bàn phím này, ghi sai cài đặt có thể làm bàn phím không gõ được nữa cho tới khi nạp lại
firmware bằng công cụ của hãng trên Windows. Ứng dụng được thiết kế để không đi tới chỗ đó.

- **Ghi không dây phải được bật.** Mỗi kết nối không dây có công tắc riêng, mặc định tắt, kèm hộp
  thoại nói rõ ứng dụng gửi gì và trường hợp xấu nhất là gì.
- **Chỉ ghi bản cài đặt trọn vẹn và đã biết.** Qua Bluetooth, bàn phím không bao giờ trả về đủ cài
  đặt, nên ứng dụng chỉ ghi từ bản nó đã đọc trọn qua đầu thu 2.4G hoặc chính nó đã ghi, và so
  phần đọc được với bản đó trước mỗi lần ghi.
- **Gói nào cũng phải được xác nhận.** Bàn phím gửi lại từng gói trong mười gói của một lần ghi.
  Gói nào thiếu hoặc khác đi là ứng dụng dừng ngay và không gửi lại.
- **Dừng khi gặp điều không giải thích được.** Đọc lại mà thấy một byte không ai giải thích được
  thì ứng dụng khoá ghi qua Bluetooth. Khoá không tự mở; khi đó đường lui là cắm dây và khôi phục
  một bản sao lưu.
- **Có những lệnh không bao giờ gửi.** Danh sách và lý do nằm ở
  [`research/wireless-write-study.md`](research/wireless-write-study.md), mục 12.

![Hộp thoại hiện ra trước khi cho phép đổi đèn qua Bluetooth](docs/screenshots/bluetooth-consent-en.png)

Trên bàn phím của tác giả, đến nay đã có 16 lần ghi qua đầu thu 2.4G và 24 lần qua Bluetooth; gói
nào cũng được xác nhận, và các lần đọc trọn sau đó khớp với nội dung đã gửi. Đó là một chiếc bàn
phím với một bản firmware. Chiếc của bạn có thể khác.

## Cài đặt

### Tải về

Tải file `.dmg` ở [bản phát hành mới nhất](https://github.com/takvirus/hi75c-pro-mac/releases/latest),
mở ra rồi kéo **Hi75C Pro** vào Applications. Cần máy Mac chip Apple Silicon chạy macOS 26; không
phải cài thêm gì khác.

Ứng dụng được ký tạm (ad hoc), chưa qua kiểm duyệt của Apple, nên lần đầu macOS sẽ không cho mở.
Bấm **Xong**, rồi vào Cài đặt hệ thống → Quyền riêng tư & Bảo mật và bấm **Vẫn mở**. Trong file
`.dmg` có sẵn bản hướng dẫn nêu ở cuối mục này; hãy đọc nó trước.

### Dựng từ mã nguồn

Cần có: máy Mac chip Apple Silicon chạy macOS 26, bộ công cụ dòng lệnh của Xcode (Swift 6.2) và
`libusb` cài bằng [Homebrew](https://brew.sh).

```bash
brew install libusb
```

```bash
git clone https://github.com/takvirus/hi75c-pro-mac.git
```

```bash
cd hi75c-pro-mac/hi75c-driver && Scripts/make-app.sh
```

Lệnh cuối tạo ra `dist/build.noindex/Hi75C Pro.app`. Kéo vào Applications rồi mở; phần hướng dẫn cài đặt sẽ dẫn
tiếp.

Để dùng đầu thu 2.4G và Bluetooth, ứng dụng cần quyền **Input Monitoring** (Cài đặt hệ thống →
Quyền riêng tư & Bảo mật). macOS gắn quyền này với đúng bản đã dựng, nên sau mỗi lần cài hoặc dựng
bản mới phải xoá ứng dụng khỏi danh sách rồi thêm lại. Ứng dụng chỉ đọc báo cáo riêng của bàn phím; nó
không đọc và không lưu những gì bạn gõ.

Trước khi dùng lần đầu, hãy đọc [`Đọc trước khi cài.txt`](hi75c-driver/Guides/%C4%90%E1%BB%8Dc%20tr%C6%B0%E1%BB%9Bc%20khi%20c%C3%A0i.txt).

## Cấu trúc dự án

| Thư mục | Nội dung |
| --- | --- |
| [`hi75c-driver/`](hi75c-driver) | Gói Swift. `Hi75Core`: giao thức, chỉnh sửa, sao lưu. `Hi75USB`: kết nối dây. `Hi75AppSupport`: mọi quyết định của ứng dụng, kiểm thử được mà không cần bàn phím. `Hi75App`: cửa sổ. `hi75ctl`: công cụ dòng lệnh. |
| [`hi75c-app-ui/`](hi75c-app-ui) | Trang mà ứng dụng hiển thị: HTML, CSS và JavaScript thuần, kèm bản mô phỏng bàn phím trên trình duyệt và bộ kiểm riêng. |
| [`hi75c-pro/`](hi75c-pro) | Trang tra phím tắt, mở riêng bằng trình duyệt nào cũng được. |
| [`research/`](research) | Các phép đo và bài nghiên cứu mà những luật an toàn trong mã dẫn tới. |

Một số chú thích trong mã nhắc tới `research/protocol-survey.md`. File đó trích dài từ các dự án
khác nên không nằm trong kho này.

## Phát triển

```bash
cd hi75c-driver && swift test
```

```bash
cd hi75c-app-ui && node check.mjs
```

```bash
cd hi75c-pro && node check-data.mjs
```

Muốn sửa giao diện mà không cần bàn phím: chạy một máy chủ file tĩnh bất kỳ ở thư mục
này, nơi có `fonts/`, rồi mở `/hi75c-app-ui/` bằng trình duyệt. Thanh ở cuối trang giả lập dây, đầu thu, Bluetooth và
các kiểu kết thúc của một lần ghi.

Nên biết trước khi sửa phần nói chuyện với bàn phím:

- Mọi gói gửi qua kết nối không dây đều đi qua ba chỗ gọi `IOHIDDeviceSetReport` trong
  `Sources/Hi75App/WirelessHID.swift`. `SafetyTests` ghim những ai được gọi tới đó và báo đỏ khi
  có đường mới.
- Kiểu dữ liệu được thiết kế để khó viết ra một lần ghi chưa kiểm: một khối phải đi từ "đã đọc"
  sang "đích" rồi "sẵn sàng" thì mới tạo được gói.
- `node check.mjs --places` báo đỏ khi có câu chữ chỉ người dùng tới một thẻ hay một mục không
  tồn tại.

## Giới hạn đã biết

- Mới đo trên một chiếc Hi75C Pro. Chiếc khác, bản firmware khác và các mẫu LEOBOG khác chưa được thử.
- Chỉ chạy trên Apple Silicon với macOS 26. Ứng dụng ký tạm (ad hoc), chưa được Apple công chứng.
- Đổi độ sáng và tốc độ qua Bluetooth đã làm và đã kiểm trong mô phỏng, nhưng chưa thử trên bàn phím.
- Hẹn giờ ngủ và núm xoay đọc lại đúng giá trị đã ghi; bàn phím có làm đúng theo đó không thì người
  dùng tự quan sát.

## Ghi nhận

Giao thức được đo trên bàn phím và đối chiếu với những gì cộng đồng đã công bố về dòng bàn phím
này, trong đó có [ddolls/OpenLeobog](https://github.com/ddolls/OpenLeobog),
[Steiner2/hi75-konfigurator](https://github.com/Steiner2/hi75-konfigurator),
[VanKhoiIT/LEOBOG](https://github.com/VanKhoiIT/LEOBOG),
[charleshuang13/leobog-hi75c-mac](https://github.com/charleshuang13/leobog-hi75c-mac),
[nuotu/leobog-one-webui](https://github.com/nuotu/leobog-one-webui) và
[not-ayan/openaula](https://github.com/not-ayan/openaula). Cảm ơn các tác giả.

## Miễn trừ và giấy phép

LEOBOG và Hi75C Pro là tên thuộc về chủ sở hữu của chúng; dự án này không liên kết với LEOBOG và
không được LEOBOG bảo trợ. Bạn tự chịu rủi ro khi dùng ứng dụng.

Phát hành theo [giấy phép MIT](LICENSE).

Bản app do `make-app.sh` dựng ra có kèm một bản [libusb](https://libusb.info), thư viện theo giấy phép
LGPL 2.1; giấy phép của nó nằm trong app. Bộ icon là [Lucide](https://lucide.dev) (ISC).
Phông chữ là [Be Vietnam Pro](https://github.com/bettergui/BeVietnamPro) (SIL Open Font License 1.1); các
file phông nằm trong thư mục `fonts/` và trong app, nên app không tải gì từ mạng.
Xem [`THIRD-PARTY-NOTICES.md`](THIRD-PARTY-NOTICES.md).
