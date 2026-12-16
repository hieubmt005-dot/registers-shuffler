# Registers Shuffler — Register File: Tổng quan B1 / B2 / B3

> Phạm vi: chỉ khối register file (RF) đứng riêng. Tích hợp vào CVE2/Croc và các kết quả mức SoC được trình bày ở file SoC.
> Chi tiết từng baseline: [[b1_shuffle]] · [[b2_dummy]] · [[b3_reshuffle]]

## 1. Mục tiêu

Registers Shuffler thay ánh xạ cố định này bằng một **hoán vị ngẫu nhiên** giữa thanh ghi kiến trúc và vị trí  vật lý. 
## 2. Các baseline

| Baseline | Tên | Thêm so với bản trước | Khi nào đổi ánh xạ |
|---|---|---|---|
| B0 | RF gốc | — (`cve2_register_file_ff`) | Không bao giờ |
| B1 | Shuffle | Hoán vị ngẫu nhiên x1..x`NumArch` | Mỗi lần reset |
| B2 | Shuffle + dummy | `NumDummy` thanh ghi giả nằm lẫn trong mảng, nạp giá trị ngẫu nhiên | Mỗi lần reset |
| B3 | Periodic reshuffle | Reshuffle định kỳ khi đang chạy, dữ liệu di chuyển theo ánh xạ mới | Mỗi lần reset và sau mỗi `ReshufflePeriod` cycle |

Mỗi baseline là một bộ RTL riêng trong `rtl/rtl_bN/`, tên module có hậu tố `_bN`.

## 3. Mô hình chung

**Chức năng các khối:**

| Khối               | Module            | Chức năng                                                                         |
| ------------------ | ----------------- | --------------------------------------------------------------------------------- |
| Controller         | `rf_shuffle_ctrl` | là 1 FSM điều khiển trạng thái của module top                                     |
| Permutation module | `rf_perm_gen`     | LFSR, `rand_below`, swap Fisher–Yates; lưu bảng `pos`; cấp số ngẫu nhiên cho fill |
| Address decoder    | `rf_addr_map`     | Index conversion, tra `pos` ra địa chỉ vật lý, sinh `*_nil` (mạch tổ hợp)         |
| Physical array     | `rf_phys_array`   | `NumPhys × DataWidth` flop, 1 write port, 2 read                                  |

## 4. Thành phần dùng chung

### 4.1. LFSR

Galois LFSR 32-bit, đa thức x³² + x²² + x² + x + 1:

```systemverilog
lfsr_d = {1'b0, lfsr_q[31:1]} ^ (lfsr_q[0] ? 32'h8020_0003 : 32'h0);
```

- Seed bằng 0 làm LFSR kẹt ở 0, nên được thay bằng 1.
- LFSR chỉ bước khi cần số ngẫu nhiên: mỗi bước Fisher–Yates, và mỗi cycle nạp dummy (ở B2, B3).

### 4.2. `rand_below(lfsr, i + 1)`

```
j = (lfsr[15:0] × (i + 1)) >> 16        // j ∈ [0, i]
```

- Bộ nhân 16 × (`PhysAw` + 1) bit, tổ hợp, cho kết quả trong 1 cycle.
- Độ lệch phân phối không quá `(i + 1) / 2¹⁶`, tức dưới 0,1% với `i ≤ 62`.

### 4.3. Fisher–Yates shuffle

```
for i = NumPhys−1 downto 1:
    j = rand_below(lfsr, i + 1)
    swap(pos[i], pos[j])
```

- Mỗi bước 1 cycle (B1, B2, và lần shuffle đầu của B3). Khi `j == i` thì swap không đổi gì, vẫn đúng.
- Lần shuffle sau reset không cần di chuyển dữ liệu, vì mọi thanh ghi đều đang bằng 0.
- Giới hạn: LFSR 32-bit chỉ sinh được tối đa 2³² chuỗi khác nhau, ít hơn rất nhiều so với `NumPhys!`.

### 4.4. Đổi địa chỉ kiến trúc sang vật lý (`rf_addr_map`)

| Bước | Port đọc A | Port đọc B | Port ghi |
|---|---|---|---|
| Index | `id_a = raddr_a − 1` | `id_b = raddr_b − 1` | `id_w = waddr − 1` |
| Tra bảng | `ra_phys = pos[id_a]` | `rb_phys = pos[id_b]` | `rd_phys = pos[id_w]` |
| Nil | `ra_nil = (raddr_a == 0)` | `rb_nil = (raddr_b == 0)` | `wd_nil = (waddr == 0)` |

- Tín hiệu `*_nil` là bắt buộc. Với địa chỉ 0, `addr − 1` tràn thành 31 và trỏ vào một entry có thật; `*_nil` ép kết quả đọc về `WordZeroVal` và chặn lệnh ghi.
- Với RV32E, `*_nil` còn bằng 1 khi `addr > NumArch`.
- Khối này là logic tổ hợp, nên **không thêm cycle nào** vào đường đọc/ghi của CPU.

### 4.5. Mảng vật lý (`rf_phys_array`)

- `NumPhys × DataWidth` flop, 2 read port tổ hợp và **1 write port**.
- Các nguồn ghi dùng chung một write port và không bao giờ ghi cùng lúc:

| Nguồn ghi                                    | B1  | B2  | B3  |
| -------------------------------------------- | --- | --- | --- |
| CPU (khi `rf_ready_o = 1` và không phải x0)  | có  | có  | có  |
| Nạp dummy (`S_FILL`)                         | —   | có  | có  |
| Di chuyển dữ liệu khi reshuffle (`S_RESHUF`) | —   | —   | có  |

- Đọc: `rdata = nil ? WordZeroVal : mem[phys]`.
- Không dùng vòng lặp generate theo `NumPhys`: reset bằng phép replication `{NumPhys{WordZeroVal}}`, ghi theo index.

## 5. So sánh ba baseline

### 5.1. Tính năng và hành vi

|                               | B1                        | B2                        | B3                                         |
| ----------------------------- | ------------------------- | ------------------------- | ------------------------------------------ |
| Hoán vị sau reset             | có                        | có                        | có                                         |
| Dummy                         | —                         | có                        | có                                         |
| Reshuffle khi đang chạy       | —                         | —                         | có                                         |
| Dữ liệu di chuyển theo ánh xạ | —                         | —                         | có (2 cycle mỗi bước)                      |
| Trạng thái FSM                | `S_SHUFFLE`, `S_RUN`      | `+ S_FILL`                | `+ S_WAIT_IDLE`, `S_RESHUF`                |
| Cần bắt tay với core          | Chỉ `rf_ready_o` lúc boot | Chỉ `rf_ready_o` lúc boot | `rf_ready_o` + `rf_hold_o` / `core_idle_i` |

### 5.2. Interface

| port          | direct | width | mô tả                                                               |
| ------------- | ------ | ----- | ------------------------------------------------------------------- |
| `clk_i`       | in     | 1     | Clock của core                                                      |
| `rst_ni`      | in     | 1     | Reset bất đồng bộ, active-low. Bằng 0 thì trở về trạng thái ban đầu |
| `test_en_i`   | in     | 1     | Không dùng (giữ để tương thích với RF gốc)                          |
| `raddr_a_i`   | in     | 5     | Địa chỉ đọc rs1                                                     |
| `rdata_a_o`   | out    | 32    | Dữ liệu rs1                                                         |
| `raddr_b_i`   | in     | 5     | Địa chỉ đọc rs2                                                     |
| `rdata_b_o`   | out    | 32    | Dữ liệu rs2                                                         |
| `waddr_a_i`   | in     | 5     | Địa chỉ ghi rd                                                      |
| `wdata_a_i`   | in     | 32    | Dữ liệu ghi                                                         |
| `we_a_i`      | in     | 1     | Write enable                                                        |
| `rf_ready_o`  | out    | 1     | `rf_ready_o` = 1 sau khi init và = 0 khi `rst_ni = 0`               |
| `core_idle_i` | in     | 1     |                                                                     |
| `rf_hold_o`   | out    | 1     | stall CPU (dành cho b3)                                             |
### 5.3. Parameter

| Parameter                           | Mặc định                    |
| ----------------------------------- | --------------------------- |
| `RV32E`, `DataWidth`, `WordZeroVal` | 0, 32, `'0`                 |
| `LfsrSeed`                          | `32'hACE1_2468`             |
| `NumDummy`                          | 8 (cho b2,b3)               |
| `ReshufflePeriod`                   | 65536 (phải `≥ 2`) (cho b3) |

`DataWidth ≤ 32` ở B2 và B3, vì dummy được nạp từ LFSR 32-bit.


### 5.4. Cấu trúc RTL

Cả ba baseline dùng chung một phân cấp 4 khối:

```
cve2_register_file_shuffle (top)
├── u_ctrl : rf_shuffle_ctrl   — FSM, bộ đếm, ready 
├── u_perm : rf_perm_gen       — LFSR, rand_below, bảng pos
├── u_map  : rf_addr_map       — đổi địa chỉ
└── u_mem  : rf_phys_array     — mảng flop, 1 write port
```


### 5.5. Số chu kỳ (RF)

`NumPhys = NumArch + NumDummy` (NumArch = 31, hoặc 15 với RV32E). `XM` = `XorMask`.

| Pha | Số cycle | Ghi chú |
|---|---|---|
| Nạp seed | 1 | `seed_pend_q`, cycle đầu sau reset |
| `S_SHUFFLE` (init) | NumPhys − 1 | Fisher–Yates, 1 cycle/bước (chỉ hoán bảng `pos`) |
| `S_FILL` | NumDummy | ghi giá trị ngẫu nhiên vào dummy, 1 entry/cycle |
| `S_REKEY` | NumArch · XM | mã hoá lại mọi thanh ghi bằng key mới |
| `S_RESHUF` (B3) | 2 · (NumPhys − 1) | swap dữ liệu thật, 2 cycle/bước (1 write port) |
| `S_WAIT_IDLE` (B3) | ≥ 0, phụ thuộc core | chờ `core_idle_i`, RF vẫn dùng được (`ready = 1`) |

Tổng:

- `InitCyc = 1 + (NumPhys − 1) + NumDummy + NumArch · XM`
- `ReshCyc = 2 · (NumPhys − 1) + NumDummy + NumArch · XM` (B3, không tính `S_WAIT_IDLE`)

Giá trị với ND = 8 (B1 không có dummy):

| | NumPhys | Init XM0 | Init XM1 | Reshuffle XM0 | Reshuffle XM1 |
|---|---|---|---|---|---|
| B1 | 31 | 31 | 62 | — | — |
| B2 | 39 | 47 | 78 | — | — |
| B3 | 39 | 47 | 78 | 84 | 115 |

- B1/B2 chỉ tốn cycle một lần lúc boot; sau đó không chặn core.
- B3 chặn core `ReshCyc` cycle sau mỗi `ReshufflePeriod` cycle chạy. Tỉ lệ dừng ≈ ReshCyc / (ReshufflePeriod + ReshCyc): với period 1024 và XM1 là 115 / 1139 ≈ 10 %.
- Các số trên được `rf_scoreboard` (check C1, C2) kiểm ở mọi lần chạy unit test và formal.


### 6.Tài nguyên SoC theo ND và XOR (bảng tổng hợp)


| Cấu hình | ND  | XM  | SoC LUTs | SoC FF | RF LUTs | RF FF | WNS (ns) | Fmax (MHz) |
| -------- | --- | --- | -------- | ------ | ------- | ----- | -------- | ---------- |
| B0       | —   | —   | 6324     | 4019   | 671     | 992   | -1,644   | 85,9       |
| B1       | 0   | 0   | 6787     | 4210   | 1160    | 1185  | -2,379   | 80,8       |
| B1       | 0   | 1   | 6843     | 4245   | 1260    | 1220  | -2,470   | 80,2       |
| B2       | 8   | 0   | 7028     | 4548   | 1449    | 1523  | -2,209   | 81,9       |
| B2       | 8   | 1   | 7179     | 4580   | 1583    | 1555  | -2,495   | 80,0       |
| B2       | 16  | 0   | 7331     | 4853   | 1766    | 1828  | -2,325   | 81,1       |
| B2       | 16  | 1   | 7415     | 4885   | 1773    | 1860  | -2,557   | 79,6       |
| B2       | 32  | 0   | 8023     | 5464   | 2437    | 2439  | -2,356   | 80,9       |
| B2       | 32  | 1   | 8163     | 5493   | 2532    | 2468  | -2,684   | 78,8       |
| B3       | 8   | 0   | 7349     | 4598   | 1554    | 1573  | -2,715   | 78,6       |
| B3       | 8   | 1   | 7375     | 4633   | 1535    | 1608  | -2,714   | 78,7       |
| B3       | 16  | 0   | 7398     | 4902   | 1675    | 1877  | -2,798   | 78,1       |
| B3       | 16  | 1   | 7531     | 4938   | 1765    | 1913  | -2,779   | 78,3       |
| B3       | 32  | 0   | 8295     | 5510   | 2494    | 2485  | -2,848   | 77,8       |
| B3       | 32  | 1   | 8353     | 5546   | 2659    | 2521  | -2,897   | 77,5       |

