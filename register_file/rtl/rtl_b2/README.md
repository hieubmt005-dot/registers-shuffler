# Registers Shuffler — `cve2_register_file_ff` (baseline1: shuffled RF)

> Trạng thái: **đặc tả thiết kế**. RTL hiện tại trong `rtl/cve2/cve2_register_file_ff.sv` vẫn là register file gốc của CVE2. Code trong mục 5 là skeleton top-level, **chưa lint/sim**.

---

## 1. Giới thiệu tổng quan

Register file (RF) gốc của CVE2 ánh xạ cố định: thanh ghi kiến trúc `xi` luôn nằm ở flop thứ `i`. Vì vậy vị trí vật lý của mỗi thanh ghi luôn giống nhau giữa các con chip và giữa các lần boot. \

**Registers Shuffler** thay ánh xạ cố định bằng một **hoán vị ngẫu nhiên**, được tạo một lần sau mỗi reset:

- Mảng vật lý gồm `NumArch` thanh ghi kiến trúc (x1..x31; x0 không có flop) cộng `NumDummy` thanh ghi giả (dummy). Tổng cộng `NumPhys = NumArch + NumDummy` entry.
- Sau reset, controller chạy thuật toán **Fisher–Yates** để tạo bảng hoán vị `pos_q`. Bảng này cho biết thanh ghi logic `id` nằm ở entry vật lý `pos_q[id]`.
- Các entry vật lý ứng với dummy được nạp giá trị ngẫu nhiên từ LFSR.
- Ở `S_RUN`, mọi truy cập đọc/ghi đi qua bảng `pos_q`. CPU vẫn thấy RF bình thường, nên ISA và decoder không đổi.


Cấu trúc file :
```
cve2_register_file_shuffle (top)
├── rf_shuffle_ctrl   — FSM điều khiển
├── rf_perm_gen       — LFSR + bảng hoán vị
├── rf_addr_map       — đổi địa chỉ kiến trúc => vật lý
└── rf_phys_array     — mảng flop lưu dữ liệu
```

Hoạt động gồm hai giai đoạn:

| Giai đoạn             | Trạng thái  | thực hiện                       | Số cycle      |
| --------------------- | ----------- | ------------------------------- | ------------- |
| 1. Khởi tạo sau reset | `S_SHUFFLE` | Fisher–Yates tạo `pos_q`        | `NumPhys − 1` |
|                       | `S_FILL`    | Nạp số ngẫu nhiên vào các dummy | `NumDummy`    |
| 2. Chạy               | `S_RUN`     |  đọc/ghi                        | —             |

| Parameter     | Mặc định        | Mô tả                                        |
| ------------- | --------------- | -------------------------------------------- |
| `RV32E`       | 0               | 1 thì `NumArch = 15`                         |
| `DataWidth`   | 32              | Độ rộng thanh ghi.                           |
| `WordZeroVal` | `'0`            | Giá trị của x0 và giá trị reset              |
| `NumDummy`    | 31              | Số thanh ghi giả                             |
| `LfsrSeed`    | `32'hACE1_2468` | Seed của LFSR; giá trị 0 được tự thay bằng 1 |

---

## 2. Chức năng của các block



| Block                 | module RTL        | Chức năng                                               |
| --------------------- | ----------------- | ------------------------------------------------------- |
| controller            | `rf_shuffle_ctrl` | Điều khiển chuỗi `S_SHUFFLE → S_FILL → S_RUN`.          |
| permutation generator | `rf_perm_gen`     | Gồm LFSR, `rand_below` và logic swap. Lưu bảng hoán vị  |
| address controller    | `rf_addr_map`     | chuyển địa chỉ logic thành vị trí vật lý                |
| mem                   | `rf_phys_array`   | lưu các giá trị của thanh ghi và đọc data từ thanh ghi  |

---

## 3. Chi tiết các block

### 3.1`rf_addr_map` (address decoder, mạch tổ hợp)


| Port          | direct | width              | Mô tả                                      |
| ------------- | ------ | ------------------ | ------------------------------------------ |
| `raddr_a_i`   | in     | 5                  | Địa chỉ **kiến trúc** đọc port A (x0..x31) |
| `raddr_b_i`   | in     | 5                  | Địa chỉ **kiến trúc** đọc port B           |
| `waddr_a_i`   | in     | 5                  | Địa chỉ **kiến trúc** ghi                  |
| `fill_idx_i`  | in     | `PhysAw`           | Chỉ số dummy `k` trong `S_FILL`            |
| `pos_i`       | in     | `NumPhys × PhysAw` | Bảng hoán vị                               |
| `ra_phys_o`   | out    | `PhysAw`           | `pos[raddr_a − 1]`                         |
| `rb_phys_o`   | out    | `PhysAw`           | `pos[raddr_b − 1]`                         |
| `rd_phys_o`   | out    | `PhysAw`           | `pos[waddr − 1]`                           |
| `fill_phys_o` | out    | `PhysAw`           | `pos[NumArch + k]`, vị trí của dummy `k`   |
| `ra_nil_o`    | out    | 1                  | Đọc x0, hoặc địa chỉ > `NumArch` (RV32E)   |
| `rb_nil_o`    | out    | 1                  | Như trên, cho port B                       |
| `wd_nil_o`    | out    | 1                  | Ghi vào x0, hoặc địa chỉ > `NumArch`       |

Ghi chú: phép so sánh `addr > NumArch` chỉ được sinh ra khi `NumArch < 31` (khối generate `g_addr_hole`). Với `NumArch = 31`, `*_nil` chỉ còn là `addr == 0` (khối `g_no_hole`).

### 3.2. `rf_perm_gen` (permutation module)

**Parameter:** `NumPhys`, `LfsrSeed`, `PhysAw`

| port        | direct | width              | Mô tả                                                            |
| ----------- | ------ | ------------------ | ---------------------------------------------------------------- |
| `clk_i`     | in     | 1                  | Clock                                                            |
| `rst_ni`    | in     | 1                  | Reset: `pos[k] = k`, `lfsr = LfsrSeed` (seed 0 được thay bằng 1) |
| `shuf_en_i` | in     | 1                  | `S_SHUFFLE`: swap `pos[i] ↔ pos[j]` và cho LFSR chạy             |
| `fill_en_i` | in     | 1                  | `S_FILL`: chỉ cho LFSR chạy, không swap                          |
| `idx_i`     | in     | `PhysAw`           | Chỉ số `i` của Fisher–Yates                                      |
| `pos_o`     | out    | `NumPhys × PhysAw` | Bảng hoán vị: `pos[id]` = entry vật lý của thanh ghi logic `id`  |
| `rnd_o`     | out    | 32                 | Giá trị LFSR hiện tại                                            |

Tín hiệu nội bộ: `lfsr_q` (trạng thái LFSR), `j` (kết quả `rand_below`, luôn thỏa `j ≤ i`), `pos_q` (bảng hoán vị).

**Các thuật toán được sử dụng**

LFSR là Galois LFSR 32-bit, đa thức x³² + x²² + x² + x + 1 (taps 32, 22, 2, 1). Nó dịch một bước mỗi cycle khi `shuf_en | fill_en`.

```systemverilog
lfsr_d = {1'b0, lfsr_q[31:1]} ^ (lfsr_q[0] ? 32'h8020_0003 : 32'h0);
```

rand_below(lfsr, i+1)

Hàm cần trả về `j` nằm đều trong `[0, i]`. 
```
j = (lfsr[15:0] × (i + 1)) >> 16        // j ∈ [0, i]
```

- Phần cứng chỉ cần một bộ nhân 16 × 6 bit, là combinational và chạy trong 1 cycle.
- Độ lệch phân phối không quá `(i+1)/2¹⁶`, tức dưới 0.1% với `i ≤ 61`. Mức này chấp nhận được cho mục đích obfuscation.
- Phương án thay thế là rejection sampling: không lệch, nhưng số cycle không cố định.

Fisher–Yates shuffle (`S_SHUFFLE`)

```
for i = NumPhys-1 downto 1:
    j = rand_below(lfsr, i+1)
    swap(pos_q[i], pos_q[j])
```

- Mỗi cycle thực hiện một swap, tổng cộng `NumPhys−1` cycle. Kết quả là một hoán vị đều trên tập `{0..NumPhys-1}`, giả sử nguồn ngẫu nhiên tốt.
- Khi `j == i`, swap không làm thay đổi gì, vẫn đúng.
- Không cần di chuyển dữ liệu: sau reset mọi thanh ghi đều bằng 0, nên đổi layout lúc này không làm mất dữ liệu. Đây là lý do baseline1 **chỉ shuffle một lần sau reset**. Muốn re-shuffle ở runtime thì phải migrate nội dung thanh ghi, việc này nằm ngoài phạm vi baseline1.


### 3.3 `rf_phys_array` (mem)

**Parameter:** `NumPhys`, `DataWidth`, `WordZeroVal`, `PhysAw`

| Port          | Hướng | Độ rộng     | Mô tả                                                     |
| ------------- | ----- | ----------- | --------------------------------------------------------- |
| `clk_i`       | in    | 1           | Clock                                                     |
| `rst_ni`      | in    | 1           | Reset bất đồng bộ, active-low. Mọi entry về `WordZeroVal` |
| `we_i`        | in    | 1           | Lệnh ghi của CPU đã qua cổng chặn                         |
| `waddr_i`     | in    | `PhysAw`    | Địa chỉ **vật lý** để ghi                                 |
| `wdata_i`     | in    | `DataWidth` | Dữ liệu CPU ghi                                           |
| `fill_en_i`   | in    | 1           | Đang nạp dummy (`S_FILL`)                                 |
| `fill_addr_i` | in    | `PhysAw`    | Entry vật lý của dummy cần nạp                            |
| `fill_data_i` | in    | `DataWidth` | Giá trị ngẫu nhiên nạp vào dummy                          |
| `raddr_a_i`   | in    | `PhysAw`    | Địa chỉ **vật lý** đọc port A                             |
| `ra_nil_i`    | in    | 1           | Bằng 1 thì ép `rdata_a_o = WordZeroVal`                   |
| `rdata_a_o`   | out   | `DataWidth` | Dữ liệu đọc port A                                        |
| `raddr_b_i`   | in    | `PhysAw`    | Địa chỉ **vật lý** đọc port B                             |
| `rb_nil_i`    | in    | 1           | Bằng 1 thì ép `rdata_b_o = WordZeroVal`                   |
| `rdata_b_o`   | out   | `DataWidth` | Dữ liệu đọc port B                                        |

Ghi chú: CPU write và fill không bao giờ cùng lúc (`S_RUN` và `S_FILL` loại trừ nhau), nên mảng chỉ có **một write port**: `wr_addr = fill_en ? fill_addr : waddr`, `wr_data = fill_en ? fill_data : wdata`.

### 3.4. `rf_shuffle_ctrl` (controller)

**Parameter:** `NumPhys`, `NumDummy`, `PhysAw`
```
Reset ──► S_SHUFFLE ──(i == 1)──► S_FILL ──(k == NumDummy-1)──► S_RUN (giữ đến reset kế tiếp)
```

| Port        | Hướng | Độ rộng  | Mô tả                                                                             |
| ----------- | ----- | -------- | --------------------------------------------------------------------------------- |
| `clk_i`     | in    | 1        | Clock                                                                             |
| `rst_ni`    | in    | 1        | Reset vào `S_SHUFFLE`, `cnt = NumPhys − 1`                                        |
| `shuf_en_o` | out   | 1        | Bằng 1 khi ở `S_SHUFFLE`                                                          |
| `fill_en_o` | out   | 1        | Bằng 1 khi ở `S_FILL`                                                             |
| `cnt_o`     | out   | `PhysAw` | `S_SHUFFLE`: `i` đếm lùi `NumPhys−1 → 1`. `S_FILL`: `k` đếm tiến `0 → NumDummy−1` |
| `ready_o`   | out   | 1        | Bằng 1 khi ở `S_RUN`                                                              |
Fill dummy (`S_FILL`)

```
for k = 0 to NumDummy-1:
    phys_q[ pos_q[NumArch + k] ] ← lfsr
```

Dummy được nạp giá trị ngẫu nhiên để các entry không dùng không lộ ra mẫu toàn 0. CPU không bao giờ đọc hay ghi các dummy.

Tín hiệu nội bộ: `state_q` (2 bit: `00` = `S_SHUFFLE`, `01` = `S_FILL`, `10` = `S_RUN`), `cnt_q`.

### 3.5. Top `cve2_register_file_shuffle`

| Port                            | Hướng | Độ rộng            | Mô tả                                                                                              |
| ------------------------------- | ----- | ------------------ | -------------------------------------------------------------------------------------------------- |
| `clk_i`                         | in    | 1                  | Clock của core                                                                                     |
| `rst_ni`                        | in    | 1                  | Reset bất đồng bộ, active-low. Khởi động lại chuỗi shuffle                                         |
| `test_en_i`                     | in    | 1                  | Không dùng (giữ để tương thích với RF gốc)                                                         |
| `raddr_a_i`                     | in    | 5                  | Địa chỉ đọc rs1                                                                                    |
| `rdata_a_o`                     | out   | `DataWidth`        | Dữ liệu rs1                                                                                        |
| `raddr_b_i`                     | in    | 5                  | Địa chỉ đọc rs2                                                                                    |
| `rdata_b_o`                     | out   | `DataWidth`        | Dữ liệu rs2                                                                                        |
| `waddr_a_i`                     | in    | 5                  | Địa chỉ ghi rd                                                                                     |
| `wdata_a_i`                     | in    | `DataWidth`        | Dữ liệu ghi (DIA)                                                                                  |
| `we_a_i`                        | in    | 1                  | Write enable                                                                                       |
| `rf_ready_o`                    | out   | 1                  | **Port mới** so với RF gốc. Lên 1 khi vào `S_RUN`; dùng để gate `fetch_enable_i` trong `cve2_core` |
| `shuf_en`                       |       | 1                  | Đang ở `S_SHUFFLE`                                                                                 |
| `fill_en`                       |       | 1                  | Đang ở `S_FILL`                                                                                    |
| `cnt` (`i` / `k`)               |       | `PhysAw`           | Chỉ số vòng lặp                                                                                    |
| `pos`                           |       | `NumPhys × PhysAw` | Bảng hoán vị                                                                                       |
| `rnd`                           |       | 32                 | Giá trị LFSR hiện tại                                                                              |
| `ra_phys`, `rb_phys`, `rd_phys` |       | `PhysAw`           | Địa chỉ vật lý                                                                                     |
| `fill_phys`                     |       | `PhysAw`           | `pos[NumArch + k]`                                                                                 |
| `ra_nil`, `rb_nil`              |       | 1                  | Đọc x0 / địa chỉ không hợp lệ                                                                      |
| `wd_nil`                        |       | 1                  | Ghi x0 / địa chỉ không hợp lệ, dùng để chặn `we_i`                                                 |

### 3.6. Address decoder (`S_RUN`)

| Bước | Port đọc A | Port đọc B | Port ghi |
|---|---|---|---|
| Index conversion | `id_a = raddr_a − 1` | `id_b = raddr_b − 1` | `tgt_id = waddr − 1` |
| Mapping lookup | `rA_phys = pos_q[id_a]` | `rB_phys = pos_q[id_b]` | `rD_phys = pos_q[tgt_id]` |
| Xử lý x0 | `ra_zero = (raddr_a == 0)` | `rb_zero = (raddr_b == 0)` | `wd_zero = (waddr == 0)` |

Khi địa chỉ là 0, `addr − 1` bị underflow thành 31 (5 bit). Vì vậy tín hiệu `*_zero` **bắt buộc** phải có để ép kết quả đọc về `WordZeroVal` và chặn lệnh ghi. Sơ đồ hiện chỉ thể hiện chặn ở phía write (`waddr ≠ 0`), chưa có ở phía read.

### 3.7. Mem — physical register array

- **Write decoder:** `WE[p] = (we_a_i & ~wd_zero & rf_ready & (rD_phys == p)) | (fill_en & (fill_phys == p))`. Hai nguồn ghi không bao giờ cùng hoạt động: fill chỉ xảy ra ở `S_FILL`, còn CPU chỉ ghi được khi `rf_ready = 1`.
- **Read mux A/B:** `rdata_a_o = ra_zero ? WordZeroVal : phys_q[rA_phys]`, port B tương tự.
- Reset bất đồng bộ, active-low, đưa mọi entry về `WordZeroVal`. Giữ nguyên style của RF gốc




### 4. Skeleton top

```systemverilog
// Shuffled register file for CVE2 (baseline1).
// Architectural x1..x31 are mapped onto NumPhys physical entries through a
// random permutation (pos_q) generated by Fisher-Yates after every reset.
module cve2_register_file_ff #(
  parameter bit                   RV32E       = 0,
  parameter int unsigned          DataWidth   = 32,
  parameter logic [DataWidth-1:0] WordZeroVal = '0,
  parameter int unsigned          NumDummy    = 31,
  parameter logic [31:0]          LfsrSeed    = 32'hACE1_2468  // must be non-zero
) (
  input  logic                 clk_i,
  input  logic                 rst_ni,
  input  logic                 test_en_i,

  input  logic [4:0]           raddr_a_i,
  output logic [DataWidth-1:0] rdata_a_o,
  input  logic [4:0]           raddr_b_i,
  output logic [DataWidth-1:0] rdata_b_o,

  input  logic [4:0]           waddr_a_i,
  input  logic [DataWidth-1:0] wdata_a_i,
  input  logic                 we_a_i,

  output logic                 rf_ready_o   // NEW: high once layout is fixed (S_RUN)
);

  localparam int unsigned NumArch = RV32E ? 15 : 31;      // x0 has no storage
  localparam int unsigned NumPhys = NumArch + NumDummy;
  localparam int unsigned PhysAw  = $clog2(NumPhys);

  // ---------------- internal signals ----------------
  logic                           shuf_en, fill_en;
  logic [PhysAw-1:0]              cnt;          // i during S_SHUFFLE, k during S_FILL
  logic [NumPhys-1:0][PhysAw-1:0] pos_q;        // logical id -> physical entry
  logic [31:0]                    rnd;
  logic [PhysAw-1:0]              ra_phys, rb_phys, rd_phys, fill_phys;
  logic                           ra_zero, rb_zero, wd_zero;

  // ---------------- controller (epoch FSM) ----------------
  rf_shuffle_ctrl #(
    .NumPhys  (NumPhys),
    .NumDummy (NumDummy)
  ) u_ctrl ();

  // ---------------- permutation module ----------------
  rf_perm_gen #(
    .NumPhys  (NumPhys),
    .LfsrSeed (LfsrSeed)
  ) u_perm ();

  // ---------------- address decoder ----------------
  rf_addr_map #(
    .NumArch (NumArch),
    .NumPhys (NumPhys)
  ) u_map ();

  // ---------------- mem ----------------
  rf_phys_array #(
    .NumPhys     (NumPhys),
    .DataWidth   (DataWidth),
    .WordZeroVal (WordZeroVal)
  ) u_mem ();

endmodule
```

---