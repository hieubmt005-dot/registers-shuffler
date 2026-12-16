# Đánh giá bảo mật: threat model và TVLA trên simulation

## 1. Threat model

### 1.1. Tài sản cần bảo vệ
Giá trị các register kiến trúc x1..x31 lưu trong register file (RF) của CVE2: khoá, dữ liệu trung gian của thuật toán mật mã, con trỏ nhạy cảm.

### 1.2. Attacker
- Đo side-channel không xâm lấn: power toàn chip, hoặc EM cục bộ đặt gần mảng RF.
- Biết toàn bộ thiết kế (Kerckhoffs): RTL, cách hoán vị, LFSR, cách mask. Không biết seed và key của lần chạy hiện tại.
- Chạy lại cùng một chương trình nhiều lần, chọn được input (fixed hoặc random), thu được N trace.
- Không probe dây trong chip, không fault injection, không đọc trực tiếp seed/key.

### 1.3. Leakage trong phạm vi bảo vệ
| Ký hiệu | Mô hình | Ý nghĩa vật lý |
|---|---|---|
| L1 | HW(word lưu) | leakage theo giá trị: tiêu thụ tĩnh, EM theo trạng thái flop |
| L2 | HW / HD của từng entry riêng | EM cục bộ: probe nhìn thấy một vùng nhỏ của mảng, phụ thuộc vị trí |

### 1.4. Ngoài phạm vi (limitation, ghi rõ)
| Ký hiệu | Leakage | Lý do |
|---|---|---|
| O1 | HD toàn cục khi ghi đè cùng một register | word cũ `a ^ k`, word mới `b ^ k`: toggle = HW(a ^ b), key triệt tiêu trong cùng epoch, giống hệt B0. Shuffle không giúp vì tổng toggle của cả mảng không phụ thuộc vị trí. |
| O2 | Datapath dạng plain: `wdata`, đầu ra mux đọc, ALU | XOR chỉ bảo vệ word lưu trong flop; giải mã là tổ hợp nên giá trị plain vẫn xuất hiện trên dây. |
| O3 | Data move khi reshuffle (B3) | ghi `v_s ^ k` đè `v_r ^ k`: toggle = HW(v_r ^ v_s). |
| O4 | Tấn công bậc 2 | mask bậc 1 với một key chung: kết hợp hai điểm đo (ví dụ entry chứa `s ^ k` và entry của một register = 0, vốn chứa đúng `k`) là khử được mask. |
| O5 | Glitch, fault, probing | ngoài phạm vi đề tài. |

### 1.5. Giả định bắt buộc
Seed của LFSR phải **khác nhau mỗi lần boot** (hoặc mỗi lần chạy thuật toán). Với seed cố định, hoán vị và key lặp lại y hệt ở mọi trace, nên mọi cơ chế đều mất tác dụng (§4, kết quả seed cố định). Seed được nạp qua port `seed_i[31:0]` của RF (ở mức SoC là `rf_seed_i` của `croc_soc`) trong cycle đầu tiên sau reset. Trên simulation, TVLA TB cấp seed ngẫu nhiên cho mỗi trace (`+fixseed` để cố định), còn SoC TB nhận `+rf_seed=<hex>`. Trên FPGA, `croc_xilinx` vẫn buộc seed cố định `32'hACE1_2468`; nguồn seed thật trên KV260 chưa làm.

## 2. Phương pháp: TVLA trên simulation

- TB: `tb/tb_rf_tvla.sv`, chạy bằng `make tvla_all` (Verilator).
- Mỗi trace: reset với seed mới, chờ `ready`, rồi chạy chương trình 6 lệnh có xử lý secret `s`: `x5 = s`, `x6 = p0`, `x7 = s ^ p0`, `x8 = p1` (đọc x5, x6), `x5 = p2` (ghi đè s), `x9 = s + p1`. Sau đó idle đến hết 400 cycle; với B3 (`ReshufflePeriod = 128`) có một lần reshuffle trong cửa sổ này.
- Fixed-vs-random: nhóm fixed dùng `s = 0xA5F0FF3C` (HW = 20), nhóm random dùng `s` ngẫu nhiên. Các giá trị public `p0..p2` và seed đều ngẫu nhiên ở cả hai nhóm. Mỗi config 20 000 trace, chia ngẫu nhiên vào hai nhóm.
- Leakage proxy được tính mỗi cycle từ word lưu thật `u_mem.mem_q`:
  - `hw_all` = Σ HW(mem[e]): L1, toàn cục
  - `hd_all` = Σ HW(mem[e] ^ mem_prev[e]): O1, toàn cục
  - `hw_e`, `hd_e`: giống hai mô hình trên nhưng tính cho từng entry riêng (L2)
- Welch t-test cho từng mẫu, ngưỡng |t| > 4,5. Không thêm noise, nên đây là trường hợp tốt nhất cho attacker.

## 3. Kết quả (max |t|, 20k trace, ND = 8)

| Config | `hw_all` (L1) | `hd_all` (O1) | `hw_e` (L2) | `hd_e` (L2) |
|---|---|---|---|---|
| B0 (gốc) | **142** | **142** | **142** | **142** |
| B1 XM0 | **141** | **141** | 4,5 | 4,2 |
| B1 XM1 | 0,2 | **141** | 3,2 | 4,2 |
| B2 XM0 | **15** | **141** | 3,1 | 4,7 |
| B2 XM1 | 1,1 | **141** | 2,9 | 4,7 |
| B3 XM0 | **15** | **141** (+5,6 lúc reshuffle) | 3,5 | 4,7 |
| B3 XM1 | 1,1 | **141** (+5,6 lúc reshuffle) | 2,9 | 4,7 |
| B2 XM1, seed cố định | **72** (*) | **142** | **72** (*) | **142** |

In đậm = leak rõ ràng. (*) chạy với `s = 0x0F0F0FFF`; với secret mặc định thì HW(s ^ K) tình cờ bằng 16 nên t ≈ 0, đó là trùng hợp chứ không phải được bảo vệ.

Kiểm tra theo số trace (80k trace): `hd_e` tăng lên 6,8 (B2 XM1) và 8,4 (B1 XM0). t tăng theo √N, đúng như dự đoán cho leakage bị pha loãng.

## 4. Đánh giá từng cơ chế

- **XOR mask** chặn được L1 hoàn toàn: `hw_all` và `hw_e` đều dưới ngưỡng ở B1/B2/B3 khi XM1. Đây là lớp duy nhất loại bỏ được leakage theo giá trị trong mô hình toàn cục.
- **Dummy (B2)**, khi không có XOR, làm `hw_all` giảm từ 141 xuống 15, vì giá trị random của dummy cộng thêm noise vào tổng. Nhưng vẫn leak, nên dummy chỉ là lớp hỗ trợ.
- **Shuffle (B1–B3)** chỉ tác động lên L2: probe cố định ở một entry thì chỉ thấy `s` với xác suất khoảng 1/NP, nên t giảm từ 142 xuống 4–5 ở 20k trace. Đây là **pha loãng chứ không xoá**: số trace attacker cần tăng khoảng NP² lần (khoảng 1000–1500 lần với NP = 31–39).
- **Reshuffle (B3)** không cải thiện thêm trong cửa sổ một lần chạy ngắn, vì hoán vị vốn đã mới ở mỗi trace. Lợi ích của nó là với chương trình chạy dài trên cùng một lần boot. Đổi lại, data move tạo thêm điểm leak O3 (t = 5,6).
- **O1 (HD toàn cục) không cơ chế nào chặn được**: t = 141 ở mọi config. Đây là giới hạn chính của thiết kế hiện tại.
- **Seed cố định phá vỡ toàn bộ**: L1 và L2 đều leak ngang B0.

Kết luận: với seed thay đổi mỗi lần chạy, B1/B2/B3 + XOR mask bảo vệ được leakage theo giá trị (L1) và làm tăng khoảng 10³ lần số trace cần cho tấn công EM cục bộ (L2), với chi phí +0,8–2,1% LUT ở mức SoC và Fmax giảm ≤ 2 MHz (overview §6.7). Leakage HD khi ghi đè (O1) và datapath dạng plain (O2) vẫn còn, cần các hướng mở rộng ở §5.

## 5. Hạn chế của phép đánh giá và hướng mở rộng

Hạn chế:
- Proxy chỉ lấy từ flop của mảng, chưa tính dây dẫn, mux và đường giải mã. Chưa có noise và chưa có trace power thật.
- Chương trình test ngắn và cố định. Chưa thử với thuật toán thật (ví dụ AES round trên CVE2).

Hướng mở rộng:
1. Nguồn seed thật trên KV260 (VIO hoặc PS ghi vào `rf_seed_i` trước khi nhả reset). Port `seed_i` đã có và đã được kiểm chứng trên simulation.
2. Precharge trước khi ghi: ghi `r` random vào entry trước khi ghi `s ^ k`, toggle khi đó là HW(r ^ s ^ k), chặn được O1. Tốn 1 cycle mỗi lần ghi hoặc một write port riêng.
3. Mỗi entry một key, đổi key khi ghi: chặn được O1 và O4, nhưng tốn area lớn.
4. TVLA có noise (`+sigma=`), và power trace từ netlist (SAIF / VCD post-synth).
