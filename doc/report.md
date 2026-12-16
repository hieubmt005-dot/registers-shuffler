# Registers Shuffler — Shuffled Register File cho CVE2 (baseline 1.2)


## 1. Spec

### 1.1. Mục tiêu

Register file (RF) gốc của CVE2 (`cve2_register_file_ff`) ánh xạ cố định: thanh ghi kiến trúc `xi` luôn nằm ở flop thứ `i`. Vị trí vật lý của mỗi thanh ghi vì vậy giống nhau giữa các chip và giữa các lần boot. 

**Mục tiêu:** thay ánh xạ cố định bằng một **hoán vị ngẫu nhiên** của các entry vật lý, tạo ra một lần sau mỗi reset. Các lệnh không thay đổi: CPU vẫn thấy một RF RV32 bình thường.

### 1.2. Chức năng

|     | Yêu cầu                                                                                                                             |
| --- | ----------------------------------------------------------------------------------------------------------------------------------- |
| F1  | Interface đọc/ghi giống `cve2_register_file_ff`: 2 port đọc tổ hợp (rs1, rs2), 1 port ghi đồng bộ (rd)                              |
| F2  | x0 luôn đọc ra  `WordZeroVal`                                                                                                       |
| F3  | Đọc và ghi cùng một thanh ghi trong cùng cycle: port đọc trả **giá trị cũ** (giá trị mới có hiệu lực sau cạnh clock)                |
| F4  | Mỗi thanh ghi kiến trúc x1..x`NumArch` được ánh xạ tới **đúng một** địa chỉ vật lý riêng; không có hai thanh ghi dùng chung địa chỉ |
| F5  | Ánh xạ được tạo bằng hoán vị ngẫu nhiên sau mỗi reset, và giữ cố định cho đến reset kế tiếp                                         |
| F6  | Mảng vật lý có thêm `NumDummy` thanh ghi giả (dummy), được nạp giá trị ngẫu nhiên; CPU không truy cập dummy                         |
| F7  | Trong lúc khởi tạo, RF báo chưa sẵn sàng (`rf_ready_o = 0`) và bỏ mọi lệnh ghi                                                      |
| F8  | Khi tích hợp vào core, core không fetch lệnh cho đến khi `rf_ready_o = 1`                                                           |
| F9  | Địa chỉ > `NumArch` (`RV32E = 1`): đọc ra `WordZeroVal` … qua `raddr_*_i`/`waddr_a_i`                                               |
### 1.3. Yêu cầu phi chức năng

|     | Yêu cầu                                                                                                           |
| --- | ----------------------------------------------------------------------------------------------------------------- |
| N1  | rst_ni` assert bất đồng bộ, **deassert đồng bộ với `clk_i`** (SoC cung cấp reset synchronizer)                    |
| N2  | Chi phí runtime: **0 cycle**, không thêm stall nào sau khi khởi tạo xong                                          |
| N3  | Chi phí khởi động: `(NumPhys − 1) + NumDummy` cycle, chỉ một lần mỗi reset                                        |
| N4  | Elaborate được dưới flow Verilator của Croc SoC (`--unroll-count 1`): không dùng vòng lặp generate theo `NumPhys` |
| N5  | Lint : kiểm tra lỗi trước khi sim                                                                                 |
| N6  | Chọn được giữa RF gốc và RF shuffle bằng một parameter lúc build, để đối chứng                                    |
- Khối chỉ có một clock domain `clk_i`, không có CDC
- rf_ready_o` lên 1 đúng một lần sau init và chỉ xuống 0 khi `rst_ni = 0`.
### 1.4. Interface

| port         | direct | width | mô tả                                                               |
| ------------ | ------ | ----- | ------------------------------------------------------------------- |
| `clk_i`      | in     | 1     | Clock của core                                                      |
| `rst_ni`     | in     | 1     | Reset bất đồng bộ, active-low. Bằng 0 thì trở về trạng thái ban đầu |
| `test_en_i`  | in     | 1     | Không dùng (giữ để tương thích với RF gốc)                          |
| `raddr_a_i`  | in     | 5     | Địa chỉ đọc rs1                                                     |
| `rdata_a_o`  | out    | 32    | Dữ liệu rs1                                                         |
| `raddr_b_i`  | in     | 5     | Địa chỉ đọc rs2                                                     |
| `rdata_b_o`  | out    | 32    | Dữ liệu rs2                                                         |
| `waddr_a_i`  | in     | 5     | Địa chỉ ghi rd                                                      |
| `wdata_a_i`  | in     | 32    | Dữ liệu ghi                                                         |
| `we_a_i`     | in     | 1     | Write enable                                                        |
| `rf_ready_o` | out    | 1     | `rf_ready_o` = 1 sau khi init và = 0 khi `rst_ni = 0`               |

### 1.5. Parameter

| Parameter     | Mặc định        | Mô tả                                                                        |
| ------------- | --------------- | ---------------------------------------------------------------------------- |
| `RV32E`       | 0               | 1 thì chỉ có x0..x15 (`NumArch = 15`)                                        |
| `DataWidth`   | 32              | Độ rộng thanh ghi. Yêu cầu `DataWidth ≤ 32` vì dummy được nạp từ LFSR 32-bit |
| `WordZeroVal` | `'0`            | Giá trị của x0 và giá trị reset                                              |
| `NumDummy`    |                 | Số thanh ghi giả                                                             |
| `LfsrSeed`    | `32'hACE1_2468` | Seed của LFSR; giá trị 0 được tự thay bằng 1                                 |


Tham số dẫn xuất:

| Ký hiệu      | Công thức                  |
| ------------ | -------------------------- |
| `NumArch`    | `RV32E ? 15 : 31`          |
| `NumPhys`    | `NumArch + NumDummy`       |
| `PhysAw`     | `$clog2(NumPhys)`          |
| Init (cycle) | `(NumPhys − 1) + NumDummy` |

Cấu hình đang đánh giá: `NumDummy = 8`, `LfsrSeed = 32'hACE1_2468`.

### 1.6. Phạm vi 

- **Seed cố định (baseline 1.1):** mọi lần reset cho ra cùng một hoán vị. Baseline này chứng minh cơ chế hoạt động 
- **Shuffle một lần sau reset:** không re-shuffle khi đang chạy
- **Dummy**: chỉ được ghi một lần ở `S_FILL`,



##  2. Logic design + verification methodology

### 2.1. Ý tưởng

- Mảng vật lý gồm `NumArch` thanh ghi kiến trúc (x1..x`NumArch`; x0 không có flop) và `NumDummy` thanh ghi dummy.
- `NumPhys = NumArch + NumDummy`.
- Bảng hoán vị `pos[0:NumPhys−1]`: thanh ghi logic `id` nằm ở entry vật lý `pos[id]`.
  - `id = 0..NumArch−1` <=> x1..x`NumArch` (`id = addr − 1`)
  - `id = NumArch..NumPhys−1`<=> dummy thứ `k = id − NumArch`
- Mã hóa: `pos[id] = pos_o[id*PhysAw +: PhysAw]` (pos[0] ở bit thấp).

- Sau reset , các thanh ghi được shuffle ; sau đó mọi truy cập đọc/ghi đều đi qua `pos`.

Hoạt động chia hai giai đoạn:

| Giai đoạn | Trạng thái | Việc thực hiện | Số cycle |
|---|---|---|---|
| 1. Khởi tạo sau reset | `S_SHUFFLE` | Fisher–Yates tạo `pos` | `NumPhys − 1` |
| | `S_FILL` | Nạp số ngẫu nhiên vào các dummy | `NumDummy` |
| 2. Chạy | `S_RUN` | Layout cố định, đọc/ghi qua `pos` | — |

### 2.2. FSM điều khiển

```
Reset ──► S_SHUFFLE ──(i == 1)──► S_FILL ──(k == NumDummy−1)──► S_RUN (giữ đến reset kế tiếp)
                     └──(NumDummy == 0)───────────────────────► S_RUN
```

| Trạng thái  | Hành động mỗi cycle                                              | Điều kiện chuyển    |
| ----------- | ---------------------------------------------------------------- | ------------------- |
| Reset       | `mem ← 0`, `pos[k] ← k`, `lfsr ← seed`, `cnt ← NumPhys−1`        | `rst_ni`=1          |
| `S_SHUFFLE` | Swap `pos[i] ↔ pos[j]`, i giảm 1 đơn vị                          | `i == 1`            |
| `S_FILL`    | `mem[pos[NumArch + k]] ← lfsr[DataWidth−1:0]`,   k tăng 1 đơn vị | `k == NumDummy − 1` |
| `S_RUN`     | `rf_ready_o`=1                                                   |                     |

Trạng thái mã hóa 2 bit (`00`, `01`, `10`). Chỉ số `i` và `k` dùng chung một bộ đếm `PhysAw` bit.

### 2.3. LFSR

Galois LFSR 32-bit, đa thức x³² + x²² + x² + x + 1, dịch một bước mỗi cycle khi `shuf_en | fill_en`:

```systemverilog
lfsr_d = {1'b0, lfsr_q[31:1]} ^ (lfsr_q[0] ? 32'h8020_0003 : 32'h0);
```

Seed bằng 0 sẽ làm LFSR kẹt ở 0, nên được thay bằng 1.

### 2.4. `rand_below(lfsr, i + 1)`

Cần `j` nằm trong `[0, i]`. 

```
j = (lfsr[15:0] × (i + 1)) >> 16        // j ∈ [0, i]
```

- Chỉ cần bộ nhân 16 × (`PhysAw` + 1) bit, tổ hợp, 1 cycle.
- Độ lệch phân phối không quá `(i + 1) / 2¹⁶`, dưới 0.1% với `i ≤ 61`.
- Phương án thay thế là rejection sampling: không lệch, nhưng số cycle không cố định.

### 2.5. Fisher–Yates shuffle

```
for i = NumPhys−1 downto 1:
    j = rand_below(lfsr, i + 1)
    swap(pos[i], pos[j])
```

- Một swap mỗi cycle. Khi `j == i`, swap không đổi gì, vẫn đúng.
- Không cần di chuyển dữ liệu, vì sau reset mọi thanh ghi đều bằng 0.
- Giới hạn: LFSR 32-bit chỉ sinh được tối đa 2³² hoán vị khác nhau, ít hơn nhiều so với `NumPhys!`.

### 2.6. Fill dummy

```
for k = 0 to NumDummy−1:
    mem[ pos[NumArch + k] ] ← lfsr[DataWidth−1:0]
```

### 2.7. Đổi địa chỉ kiến trúc sang vật lý

| Bước | Port đọc A | Port đọc B | Port ghi |
|---|---|---|---|
| Index conversion | `id_a = raddr_a − 1` | `id_b = raddr_b − 1` | `id_w = waddr − 1` |
| Mapping lookup | `ra_phys = pos[id_a]` | `rb_phys = pos[id_b]` | `rd_phys = pos[id_w]` |
| Nil | `ra_nil = (raddr_a == 0)` | `rb_nil = (raddr_b == 0)` | `wd_nil = (waddr == 0)` |

- Khi địa chỉ bằng 0, `addr − 1` tràn thành 31 và trỏ vào một entry có thật. Tín hiệu `*_nil` bắt buộc phải có: ép kết quả đọc về `WordZeroVal` và chặn lệnh ghi.
- Với RV32E (`NumArch = 15`), `*_nil` còn bằng 1 khi `addr > NumArch`, để x16..x31 không trỏ vào vùng dummy.

### 2.8. Mảng vật lý

- **Một write port:** CPU chỉ ghi ở `S_RUN`, fill chỉ ở `S_FILL`, nên hai nguồn ghi không bao giờ cùng lúc:
  `we = (we_cpu & !wd_nil & ready) | fill_en`, `waddr = fill_en ? fill_phys : rd_phys`, 
-  `wdata = fill_en ? lfsr[DataWidth−1:0] : wdata_cpu`
- **Hai read port tổ hợp:** `rdata_a = ra_nil ? WordZeroVal : mem[ra_phys]`, port B tương tự.

### 2.9. Phương pháp kiểm chứng

**Mức unit (RF đứng riêng):**

- **Testbench self-checking**, một DUT, seed cố định (`LfsrSeed = 32'hACE1_2468`, `NumDummy = 8`).
**Test plan:**

| Test | Kịch bản                                                 | Kiểm tra                                                                                                                                                                                                                                                    |
| ---- | -------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| T1   | Init lần đầu sau reset                                   | `rf_ready_o` =1 sau `(NumPhys − 1) + NumDummy` cycle                                                                                                                                                                                                        |
| T2   | Reset bất đồng bộ giữa `S_FILL`                          | (a) Ngay khi `rst_ni = 0`,: `state_q = S_SHUFFLE`, `cnt_q = NumPhys − 1`, `lfsr_q = seed`, `rf_ready_o = 0`, `pos_q` về identity, `mem_q` về 0. (b) rst_ni=1: init lại mất đúng số cycle; hoán vị và giá trị dummy giống hệt lần init đầu; x1..x31 đọc ra 0 |
| T3   | Ghi x1..x31 = 1..31, đọc lại; ghi x0; đọc-ghi cùng cycle | Cả hai port đọc ra đúng giá trị; giá trị của x nằm đúng tại `mem_q[pos[r−1]]` ; ghi `FFFFFFFF` vào x0 không có tác dụng; đọc trong cùng cycle ghi trả **giá trị cũ**, cycle sau trả **giá trị mới**                                                         |

Ghi chú về T3: 31 thanh ghi được ghi 31 giá trị khác nhau rồi đọc lại đúng, nên không có hai thanh ghi kiến trúc nào dùng chung một entry vật lý .


**Mức SoC:**

- Chạy firmware trên Croc SoC hai lần, với `RegFileShuffle = 0` và `= 1`. Output firmware phải giống hệt; bản shuffle chỉ chậm hơn đúng số cycle init lúc boot (F8).

**Công cụ:** Verilator 5.028 (lint, sim, `--timing`), GTKWave, Vivado xsim (tùy chọn), Makefile (`lint`, `sim`, `wave`, `xsim`, `clean`).

## 2.10 Hành vi theo cycle 
Khi NumDummy = 8

| Cycle    | state       | cnt      | Việc làm ở cạnh cuối cycle          | `rf_ready_o` |
| -------- | ----------- | -------- | ----------------------------------- | ------------ |
| 0        | `S_SHUFFLE` | 38       | swap `pos[38] <=> pos[j]`           | 0            |
| 1..37    | `S_SHUFFLE` | 37..1    | swap; khi cnt = 1 thì sang `S_FILL` | 0            |
| 38..45   | `S_FILL`    | k = 0..7 | ghi dummy k                         | 0            |
| 46 ->... | `S_RUN`     | 0        | đọc/ghi CPU                         | **1**        |
- Trong lúc init, mọi lần đọc x0..x31 đều bằng `WordZeroVal`
- Đọc và ghi cùng thanh ghi trong cùng cycle: `rdata` là giá trị cũ, sang cycle sau là giá trị mới
## Bước 3. Hardware design

### 3.1. Block diagram

**Phân cấp:**

```
cve2_register_file_shuffle (top)
├── u_ctrl : rf_shuffle_ctrl   — FSM điều khiển
├── u_perm : rf_perm_gen       — LFSR + rand_below + bảng hoán vị
├── u_map  : rf_addr_map       — đổi địa chỉ kiến trúc → vật lý
└── u_mem  : rf_phys_array     — mảng flop lưu dữ liệu
```

**Kết nối:**

```
                      ┌──────────── u_ctrl ────────────┐
                      │ shuf_en   fill_en   cnt   ready├──► rf_ready_o
                      └────┬────────┬────────┬─────────┘
                           ▼        ▼        ▼
CPU ── raddr/waddr ──► u_map ◄── pos ── u_perm ── rnd ──┐
                        │ *_phys, *_nil                  │
                        ▼                                ▼
CPU ── wdata, we ───► u_mem ─────────────────────────────┘ ──► rdata_a/b ──► CPU
```

**Chức năng các khối:**

| Khối               | Module            | Chức năng                                                                                      |
| ------------------ | ----------------- | ---------------------------------------------------------------------------------------------- |
| Controller         | `rf_shuffle_ctrl` | FSM `S_SHUFFLE → S_FILL → S_RUN`; sinh `shuf_en`, `fill_en`, chỉ số ``` `i`/`k`, `ready_o` ``` |
| Permutation module | `rf_perm_gen`     | LFSR, `rand_below`, swap Fisher–Yates; lưu bảng `pos`; cấp số ngẫu nhiên cho fill              |
| Address decoder    | `rf_addr_map`     | Index conversion, tra `pos` ra địa chỉ vật lý, sinh `*_nil` (mạch tổ hợp)                      |
| Physical array     | `rf_phys_array`   | `NumPhys × DataWidth` flop, 1 write port, 2 read mux                                           |

**Vị trí trong SoC:** RF nằm bên trong core CVE2, không nằm trên OBI crossbar. `rf_ready_o` được AND với `fetch_enable_i` trong `cve2_core`, nên core đứng yên ở state `RESET` của `cve2_controller` cho đến khi RF sẵn sàng.

```
              OBI Crossbar
   ────────────────┬──────────────────────
            instr  │  data
         ┌─────────▼──────────────────────────────────┐
         │ cve2_core                                  │
         │  IF ─► ID ──raddr/waddr──► ┌──────────────────────────────┐
         │        ▲                   │ cve2_register_file_shuffle   │
         │        │ fetch_enable_i    │ (thay cve2_register_file_ff) │
         │        └──── & rf_ready ◄──┤ rf_ready_o                   │
         │                            └──────────────────────────────┘
         └────────────────────────────────────────────┘
```

### 3.2. RTL design

#### 3.2.1. Danh sách file

| File | Module |
|---|---|
| `rf_shuffle_ctrl.sv` | Controller |
| `rf_perm_gen.sv` | Permutation module |
| `rf_addr_map.sv` | Address decoder |
| `rf_phys_array.sv` | Physical array |
| `cve2_register_file_shuffle.sv` | Top |

#### 3.2.2. `rf_phys_array`

**Parameter:** `NumPhys`, `DataWidth`, `WordZeroVal`, `PhysAw`

| port          | direct | width       | mô tả                                         |
| ------------- | ------ | ----------- | --------------------------------------------- |
| `clk_i`       | in     | 1           | Clock                                         |
| `rst_ni`      | in     | 1           | Reset bất đồng bộ; mọi entry về `WordZeroVal` |
| `we_i`        | in     | 1           | Lệnh ghi CPU đã qua cổng chặn                 |
| `waddr_i`     | in     | `PhysAw`    | Địa chỉ vật lý ghi                            |
| `wdata_i`     | in     | `DataWidth` | Dữ liệu CPU ghi                               |
| `fill_en_i`   | in     | 1           | Đang nạp dummy                                |
| `fill_addr_i` | in     | `PhysAw`    | Entry vật lý của dummy                        |
| `fill_data_i` | in     | `DataWidth` | Giá trị nạp vào dummy                         |
| `raddr_a_i`   | in     | `PhysAw`    | Địa chỉ vật lý đọc port A                     |
| `ra_nil_i`    | in     | 1           | `rdata_a_o = WordZeroVal`                     |
| `rdata_a_o`   | out    | `DataWidth` | Dữ liệu port A                                |
| `raddr_b_i`   | in     | `PhysAw`    | Địa chỉ vật lý đọc port B                     |
| `rb_nil_i`    | in     | 1           | Ép `rdata_b_o = WordZeroVal`                  |
| `rdata_b_o`   | out    | `DataWidth` | Dữ liệu port B                                |

Hiện thực: reset bằng phép replication `{NumPhys{WordZeroVal}}` và ghi bằng index `mem_q[wr_addr]`, không dùng vòng lặp generate (yêu cầu N4).

#### 3.2.3. `rf_addr_map`

**Parameter:** `NumArch`, `NumPhys`, `PhysAw`

| port          | direct | width              | mô tả                        |
| ------------- | ------ | ------------------ | ---------------------------- |
| `raddr_a_i`   | in     | 5                  | Địa chỉ kiến trúc đọc port A |
| `raddr_b_i`   | in     | 5                  | Địa chỉ kiến trúc đọc port B |
| `waddr_a_i`   | in     | 5                  | Địa chỉ kiến trúc ghi        |
| `fill_idx_i`  | in     | `PhysAw`           | Chỉ số dummy `k`             |
| `pos_i`       | in     | `NumPhys × PhysAw` | Bảng hoán vị                 |
| `ra_phys_o`   | out    | `PhysAw`           | `pos[raddr_a − 1]`           |
| `rb_phys_o`   | out    | `PhysAw`           | `pos[raddr_b − 1]`           |
| `rd_phys_o`   | out    | `PhysAw`           | `pos[waddr − 1]`             |
| `fill_phys_o` | out    | `PhysAw`           | `pos[NumArch + k]`           |
| `ra_nil_o`    | out    | 1                  | Đọc x0 / địa chỉ > `NumArch` |
| `rb_nil_o`    | out    | 1                  | Như trên, port B             |
| `wd_nil_o`    | out    | 1                  | Ghi x0 / địa chỉ > `NumArch` |

Hiện thực: phép so sánh `addr > NumArch` chỉ sinh ra khi `NumArch < 31` (generate `g_addr_hole`); với `NumArch = 31` dùng `g_no_hole`, chỉ còn `addr == 0`. Cách này tránh warning `CMPCONST` (phép so sánh luôn sai).

#### 3.2.4. `rf_perm_gen`

**Parameter:** `NumPhys`, `LfsrSeed`, `PhysAw`

| port        | direct | width              | mô tả                                   |
| ----------- | ------ | ------------------ | --------------------------------------- |
| `clk_i`     | in     | 1                  | Clock                                   |
| `rst_ni`    | in     | 1                  | Reset: `pos[k] = k`, `lfsr = LfsrSeed`  |
| `shuf_en_i` | in     | 1                  | Swap `pos[i] ↔ pos[j]` và cho LFSR chạy |
| `fill_en_i` | in     | 1                  | Chỉ cho LFSR chạy                       |
| `idx_i`     | in     | `PhysAw`           | Chỉ số `i`                              |
| `pos_o`     | out    | `NumPhys × PhysAw` | Bảng hoán vị                            |
| `rnd_o`     | out    | 32                 | Giá trị LFSR hiện tại                   |

Tín hiệu nội bộ: `lfsr_q`, `j` (kết quả `rand_below`, luôn `≤ i`), `pos_q`.

#### 3.2.5. `rf_shuffle_ctrl`

**Parameter:** `NumPhys`, `NumDummy`, `PhysAw`

| port        | direct | width    | mô tả                                                      |
| ----------- | ------ | -------- | ---------------------------------------------------------- |
| `clk_i`     | in     | 1        | Clock                                                      |
| `rst_ni`    | in     | 1        | Reset vào `S_SHUFFLE`, `cnt = NumPhys − 1`                 |
| `shuf_en_o` | out    | 1        | Bằng 1 ở `S_SHUFFLE`                                       |
| `fill_en_o` | out    | 1        | Bằng 1 ở `S_FILL`                                          |
| `cnt_o`     | out    | `PhysAw` | `i` đếm lùi trong `S_SHUFFLE`; `k` đếm tiến trong `S_FILL` |
| `ready_o`   | out    | 1        | Bằng 1 ở `S_RUN`                                           |

Tín hiệu nội bộ: `state_q` (`00` = `S_SHUFFLE`, `01` = `S_FILL`, `10` = `S_RUN`), `cnt_q`.

#### 3.2.6. Top `cve2_register_file_shuffle`

Port và parameter như mục 1.4 và 1.5. Tín hiệu inout :

| Tín hiệu                        | Độ rộng            | Mô tả                         |
| ------------------------------- | ------------------ | ----------------------------- |
| `shuf_en`                       | 1                  | Đang ở `S_SHUFFLE`            |
| `fill_en`                       | 1                  | Đang ở `S_FILL`               |
| `cnt`                           | `PhysAw`           | Chỉ số `i` / `k`              |
| `pos`                           | `NumPhys × PhysAw` | Bảng hoán vị                  |
| `rnd`                           | 32                 | Giá trị LFSR                  |
| `ra_phys`, `rb_phys`, `rd_phys` | `PhysAw`           | Địa chỉ vật lý                |
| `fill_phys`                     | `PhysAw`           | `pos[NumArch + k]`            |
| `ra_nil`, `rb_nil`              | 1                  | Đọc x0 / địa chỉ không hợp lệ |
| `wd_nil`                        | 1                  | Ghi x0 / địa chỉ không hợp lệ |


#### 3.2.7. Tích hợp vào CVE2

| File | Thay đổi |
|---|---|
| `rtl/cve2/Bender.yml` | Thêm 5 file RTL |
| `rtl/cve2/cve2_core.sv` | Thêm parameter `RegFileShuffle`; khai báo `rf_ready`; `.fetch_enable_i(fetch_enable_i & rf_ready)` ở `cve2_id_stage`; generate chọn `cve2_register_file_shuffle` hoặc `cve2_register_file_ff` (nhánh gốc nối `rf_ready = 1'b1`) |
| `rtl/cve2/cve2_core_tracing.sv` | Thêm parameter `RegFileShuffle` và truyền xuống `cve2_core` |
| `rtl/core_wrap.sv` | `.RegFileShuffle(1'b1)` |

`RegFileShuffle` được chọn lúc build: `0` cho phần cứng giống hệt CVE2 gốc, `1` dùng RF shuffle. Nhánh không chọn không được tổng hợp (yêu cầu N6). Chi tiết từng bước xem `integration.md`.

---

## Bước 4. Verification

### 4.1. Functional

#### 4.1.1. Môi trường
- Unit: `tb_rf_shuffle.sv`, Verilator 5.028, chạy `make sim` trong `register_file/`.
  Cấu hình: `NumDummy = 8`, `LfsrSeed = 32'hACE1_2468`.

- SoC: Croc, `PROFILE=base` (`ARCH=original`, không DMA/AUX, OBI crossbar 4 manager),clock 20 MHz, firmware `helloworld` nạp qua JTAG, kết quả in qua UART.
  RF shuffle trong `cve2_core`: `NumDummy = 8`, `LfsrSeed = 32'hACE1_2468` (giống unit test).
#### 4.1.2. Kết quả mức unit

| Test | Requirement | Kết quả | Bằng chứng                                                                 |
| ---- | ----------- | ------- | -------------------------------------------------------------------------- |
| T1   | F5, F7, N3  | PASS    | `rf_ready_o` lên 1 ở cycle 46 = (39 − 1) + 8                               |
| T2   | F5, N1      | PASS    | Sau reset giữa `S_FILL`: hoán vị và giá trị dummy giống hệt lần đầu        |
| T3   | F1–F4       | PASS    | x1..x31 đọc đúng; ghi x0 không tác dụng; đọc–ghi cùng cycle trả giá trị cũ |

Bảng ánh xạ sau init (trích): x1 → entry 22, x7 → 16, x31 → 27.
Dummy nằm ở entry 24, 17, 1, 2, 38, 10, 21, 5. LFSR cuối init: `06d0414a`.
![[Pasted image 20261126235501.png]]

#### 4.1.3. Kết quả mức SoC


| Cấu hình             | Output UART | x1..x31 cuối | Kết thúc     | Ghi chú                                           |
| -------------------- | ----------- | ------------ | ------------ | ------------------------------------------------- |
| `RegFileShuffle = 0` | hello PASS  | tham chiếu   | 6 356 750 ns | RF gốc                                            |
| `RegFileShuffle = 1` | giống hệt   | giống 31/31  | 6 356 750 ns | `rf_ready` = 1 tại 2 500 ns, LFSR cuối `06d0414a` |
So sánh dump `[ARCH]` của hai lần chạy: giá trị x1..x31 giống nhau
→ shuffle không làm đổi kết quả chương trình (F1, F8).


### 4.2. Timing

### 4.3. FPGA
