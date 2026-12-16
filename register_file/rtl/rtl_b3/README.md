# Registers Shuffler — B3: Periodic Reshuffle cho Register File CVE2

## 1. Spec

### 1.1. Mục tiêu

Ở B2, hoán vị giữa thanh ghi kiến trúc và entry vật lý chỉ được tạo một lần sau reset và giữ cố định cho tới reset kế tiếp. Nếu một kẻ tấn công quan sát đủ lâu, hắn có thể học được ánh xạ này.

**Mục tiêu của B3:** trong lúc chạy, cứ sau `ReshufflePeriod` cycle thì **tạo một hoán vị mới**. Dữ liệu được **di chuyển theo ánh xạ mới**, nên giá trị của x1..x`NumArch` không đổi. Giá trị của các dummy được nạp lại. Từ phía phần mềm, CPU vẫn thấy một RF RV32 bình thường.

B3 được xây trên B2: giữ nguyên toàn bộ cơ chế shuffle, dummy và address mapping, chỉ thêm phần reshuffle định kỳ.

### 1.2. Chức năng

|     | Yêu cầu |
| --- | --- |
| F1  | Interface đọc/ghi giống `cve2_register_file_ff`: 2 port đọc tổ hợp, 1 port ghi đồng bộ |
| F2  | x0 luôn đọc ra `WordZeroVal`; ghi vào x0 không có tác dụng |
| F3  | Đọc và ghi cùng một thanh ghi trong cùng cycle: port đọc trả giá trị cũ |
| F4  | Ở mọi thời điểm, mỗi thanh ghi x1..x`NumArch` ánh xạ tới đúng một entry vật lý riêng |
| F5  | Sau reset: Fisher–Yates tạo hoán vị đầu tiên, sau đó nạp các dummy (giống B2) |
| F6  | Sau mỗi `ReshufflePeriod` cycle ở trạng thái chạy, RF tạo một hoán vị mới |
| F7  | Reshuffle **giữ nguyên giá trị kiến trúc**: đọc x1..x`NumArch` sau reshuffle ra đúng giá trị trước reshuffle |
| F8  | Sau mỗi lần reshuffle, các dummy được nạp lại giá trị ngẫu nhiên mới |
| F9  | Trước khi reshuffle, RF yêu cầu core dừng (`rf_hold_o = 1`) và chỉ bắt đầu khi core báo rảnh (`core_idle_i = 1`) |
| F10 | Lệnh đang dở trong core vẫn được ghi kết quả khi RF đang chờ (`S_WAIT_IDLE`) |
| F11 | Trong lúc reshuffle, RF báo chưa sẵn sàng (`rf_ready_o = 0`) và bỏ mọi lệnh ghi của CPU |
| F12 | LFSR **không** reset giữa các lần reshuffle, nên mỗi lần cho một hoán vị khác |

### 1.3. Yêu cầu phi chức năng

| Mã  | Yêu cầu |
| --- | --- |
| N1  | `rst_ni` assert bất đồng bộ, deassert đồng bộ với `clk_i` |
| N2  | Chi phí khởi động: `(NumPhys − 1) + NumDummy` cycle (giống B2) |
| N3  | Chi phí mỗi lần reshuffle: `T_reshuf = 1 + 2·(NumPhys − 1) + NumDummy` cycle core bị dừng |
| N4  | Overhead runtime ≈ `(T_reshuf + d) / ReshufflePeriod`, với `d` là thời gian chờ core rảnh |
| N5  | Sau mỗi lần reshuffle, core được chạy đủ `ReshufflePeriod` cycle (không bị "đói") |
| N6  | Elaborate được dưới flow Verilator của Croc (`--unroll-count 1`): không dùng vòng lặp generate theo `NumPhys` |
| N7  | Lint sạch với `verilator --lint-only -Wall` |
| N8  | Chọn được RF gốc / B1 / B2 / B3 bằng parameter `RfBaseline` lúc build |

### 1.4. Interface

| port          | direct | width | mô tả |
| ------------- | ------ | ----- | ----- |
| `clk_i`       | in     | 1     | Clock của core |
| `rst_ni`      | in     | 1     | Reset bất đồng bộ, active-low |
| `test_en_i`   | in     | 1     | Không dùng (giữ để tương thích với RF gốc) |
| `raddr_a_i`   | in     | 5     | Địa chỉ đọc rs1 |
| `rdata_a_o`   | out    | 32    | Dữ liệu rs1 |
| `raddr_b_i`   | in     | 5     | Địa chỉ đọc rs2 |
| `rdata_b_o`   | out    | 32    | Dữ liệu rs2 |
| `waddr_a_i`   | in     | 5     | Địa chỉ ghi rd |
| `wdata_a_i`   | in     | 32    | Dữ liệu ghi |
| `we_a_i`      | in     | 1     | Write enable |
| `core_idle_i` | in     | 1     | **Mới.** 1 = không có lệnh trong ID stage, RF có thể reshuffle |
| `rf_ready_o`  | out    | 1     | 1 = ánh xạ dùng được (`S_RUN`, `S_WAIT_IDLE`) |
| `rf_hold_o`   | out    | 1     | **Mới.** 1 = core không được đưa lệnh mới vào ID |

### 1.5. Parameter

| Parameter         | Mặc định       | Mô tả |
| ----------------- | -------------- | ----- |
| `RV32E`           | 0              | 1 thì chỉ có x0..x15 (`NumArch = 15`) |
| `DataWidth`       | 32             | Độ rộng thanh ghi; phải `≤ 32` vì dummy nạp từ LFSR 32-bit |
| `WordZeroVal`     | `'0`           | Giá trị của x0 và giá trị reset |
| `NumDummy`        | 8              | Số thanh ghi giả |
| `LfsrSeed`        | `32'hACE1_2468`| Seed của LFSR; 0 được thay bằng 1 |
| `ReshufflePeriod` | 65536          | **Mới.** Số cycle ở `S_RUN` giữa hai lần reshuffle; phải `≥ 2`. SoC dùng 1024 |

Tham số dẫn xuất: `NumArch = RV32E ? 15 : 31`, `NumPhys = NumArch + NumDummy`, `PhysAw = $clog2(NumPhys)`.

### 1.6. Phạm vi và giả định

- `core_idle_i` được nối với `~instr_valid_id` của CVE2: "rảnh" nghĩa là ID stage không giữ lệnh nào.
- Seed cố định: chuỗi hoán vị giống nhau sau mỗi lần reset. Seed từ TRNG nằm ngoài phạm vi B3.
- Chưa đánh giá: interrupt hoặc debug request đến đúng lúc RF đang hold; `RV32E = 1`; diện tích và timing; hiệu quả an ninh.

## 2. Logic design + verification methodology

### 2.1. Ý tưởng

Giữ nguyên cấu trúc của B2: mảng `NumPhys` entry, bảng hoán vị `pos[id]` (thanh ghi logic `id` nằm ở entry `pos[id]`), `id = addr − 1` cho x1..x`NumArch`, và `id = NumArch + k` cho dummy `k`.

Khác biệt: sau khi khởi tạo, RF chạy theo chu kỳ:

| Giai đoạn | Trạng thái | Việc thực hiện | Số cycle |
|---|---|---|---|
| 1. Khởi tạo sau reset | `S_SHUFFLE` | Fisher–Yates tạo `pos`, không di chuyển dữ liệu (mọi giá trị đều là 0) | `NumPhys − 1` |
| | `S_FILL` | Nạp dummy | `NumDummy` |
| 2. Chạy | `S_RUN` | Đọc/ghi qua `pos`, đếm cycle | `ReshufflePeriod` |
| 3. Chờ core | `S_WAIT_IDLE` | Dừng core nhận lệnh mới, chờ lệnh trong ID xong | ≥ 1 |
| 4. Reshuffle | `S_RESHUF` | Fisher–Yates **kèm di chuyển dữ liệu**, 2 cycle mỗi bước | `2·(NumPhys − 1)` |
| | `S_FILL` | Nạp lại dummy, rồi quay về `S_RUN` | `NumDummy` |

### 2.2. FSM điều khiển

```
Reset ─► S_SHUFFLE ─(i==1)─► S_FILL ─(k==NumDummy−1)─► S_RUN ─(per==ReshufflePeriod−1)─► S_WAIT_IDLE
                                ▲                         ▲                                    │
                                │                         └──────── (NumDummy == 0) ──┐        │ core_idle_i
                                └──────────── (i==1 ở cuối phase b) ── S_RESHUF ◄──────┴────────┘
```

| Trạng thái    | Mã  | Hành động mỗi cycle                                    | Điều kiện chuyển             | `rf_ready_o` | `rf_hold_o` |
| ------------- | --- | ------------------------------------------------------ | ---------------------------- | ------------ | ----------- |
| `S_SHUFFLE`   | 0   | Swap `pos[i] ↔ pos[j]`, `i` giảm 1                     | `i == 1`                     | 0            | 1           |
| `S_FILL`      | 1   | `mem[pos[NumArch+k]] ← lfsr`, `k` tăng 1               | `k == NumDummy − 1`          | 0            | 1           |
| `S_RUN`       | 2   | CPU đọc/ghi; `per` tăng 1                              | `per == ReshufflePeriod − 1` | 1            | 0           |
| `S_WAIT_IDLE` | 3   | CPU vẫn đọc/ghi được; core không nhận lệnh mới         | `core_idle_i == 1`           | 1            | 1           |
| `S_RESHUF`    | 4   | Phase a/b xen kẽ; cuối phase b: swap `pos`, `i` giảm 1 | `i == 1` ở cuối phase b      | 0            | 1           |

- Trạng thái mã hóa 3 bit; các mã 5..7 không dùng tới và rơi về `S_RUN`.
- `ready_o = (S_RUN || S_WAIT_IDLE)`, `hold_o = (state ≠ S_RUN)`.
- Bộ đếm `per` rộng `$clog2(ReshufflePeriod)` bit và **chỉ đếm khi ở `S_RUN`** (yêu cầu N5).

### 2.3. Reshuffle có di chuyển dữ liệu

Mỗi bước Fisher–Yates ở `S_RESHUF`:

```
a = pos[i];  b = pos[j];            // j = rand_below(lfsr, i + 1)
swap(pos[i], pos[j])                // ánh xạ mới
swap(mem[a], mem[b])                // dữ liệu đi theo ánh xạ
```

Sau bước này, thanh ghi logic `i` trỏ tới `b`, nơi đang chứa dữ liệu cũ của `i`; thanh ghi `j` cũng tương tự. Vì vậy giá trị kiến trúc không đổi (F7).

Mảng chỉ có **một write port**, nên một lần swap dữ liệu tốn 2 cycle:

| Phase           | Ghi vào mảng      | Thanh ghi tạm  | `pos` và LFSR                          |
| --------------- | ----------------- | -------------- | -------------------------------------- |
| a (`phase = 0`) | `mem[a] ← mem[b]` | `tmp ← mem[a]` | giữ nguyên                             |
| b (`phase = 1`) | `mem[b] ← tmp`    | —              | swap `pos[i] ↔ pos[j]`, LFSR bước tiếp |

`pos` và LFSR chỉ cập nhật ở cuối phase b, nên `i`, `j`, `a`, `b` ổn định suốt hai phase. Trong `S_RESHUF` core đang bị dừng, nên hai read port được "mượn" để đọc `mem[a]` và `mem[b]`.

### 2.4. LFSR và `rand_below`

Giữ nguyên như B2: Galois LFSR 32-bit, đa thức x³² + x²² + x² + x + 1, và `j = (lfsr[15:0] × (i + 1)) >> 16`.

Điểm khác: LFSR bước ở mỗi bước Fisher–Yates (`S_SHUFFLE`, hoặc cuối phase b của `S_RESHUF`) và ở mỗi cycle `S_FILL`, và **không reset giữa các lần reshuffle**. Vì vậy mỗi lần reshuffle tạo ra hoán vị khác và giá trị dummy khác (F8, F12). Chuỗi hoán vị vẫn tất định theo seed.

### 2.5. Bắt tay với core

```
S_RUN hết chu kỳ ─► rf_hold_o = 1 ─► IF stage ngừng đưa lệnh mới vào ID
                                    lệnh đang ở ID chạy tiếp, vẫn ghi RF được (ready = 1)
                 ─► core_idle_i = 1 (ID trống) ─► S_RESHUF: ready = 0, CPU ghi bị chặn
```

- `S_WAIT_IDLE` giữ `ready = 1` để lệnh đang dở (load, branch, …) hoàn tất và ghi kết quả (F10).
- Từ `S_RESHUF` trở đi `ready = 0`; port ghi CPU bị chặn bằng `we_a_i && !wd_nil && rf_ready_o` (F11).

### 2.6. Ngân sách cycle

| `NumDummy` | `NumPhys` | Init (`NumPhys−1+ND`) | `T_reshuf` (`1 + 2·(NumPhys−1) + ND`) |
|---|---|---|---|
| 8  | 39 | 46 | 85 |
| 16 | 47 | 62 | 109 |
| 32 | 63 | 94 | 157 |

`T_reshuf` gồm 1 cycle `S_WAIT_IDLE` tối thiểu, `2·(NumPhys−1)` cycle swap và `NumDummy` cycle fill. Khi lệnh trong ID chưa xong, `S_WAIT_IDLE` kéo dài thêm `d` cycle.

Mô hình overhead: `cycle_B3 ≈ cycle_B0 × (1 + (T_reshuf + d) / ReshufflePeriod)`.

### 2.7. Hành vi theo cycle một lần reshuffle (`NumDummy = 8`, core rảnh ngay)

| Cycle (từ lúc hết `S_RUN`) | state | cnt / phase | Việc làm | ready | hold |
|---|---|---|---|---|---|
| 0 | `S_WAIT_IDLE` | — | chờ `core_idle_i` | 1 | 1 |
| 1, 2 | `S_RESHUF` | i = 38, a / b | swap dữ liệu `mem[pos[38]] ↔ mem[pos[j]]`, rồi swap `pos` | 0 | 1 |
| 3..76 | `S_RESHUF` | i = 37..1 | như trên | 0 | 1 |
| 77..84 | `S_FILL` | k = 0..7 | nạp lại dummy | 0 | 1 |
| 85 → | `S_RUN` | per = 0.. | CPU chạy | 1 | 0 |

### 2.8. Phương pháp kiểm chứng

**Mức unit:** testbench self-checking `tb_rf_shuffle_b3.sv`. TB đóng vai core: tự điều khiển `core_idle_i` và không bắt đầu truy cập mới khi `rf_hold_o = 1` (trừ T6, cố ý vi phạm). Cấu hình: `NumDummy = 8`, `ReshufflePeriod = 64`, `LfsrSeed = 32'hACE1_2468`; golden model là mảng `gold[32]`.

| Test | Kịch bản | Kiểm tra |
|---|---|---|
| T1 | Init lần đầu; ghi x7 trong lúc init | Latency = `(NumPhys−1)+NumDummy` = 46; lần ghi bị bỏ; `pos` là hoán vị hợp lệ |
| T3 | Ghi x1..x31, đọc lại trên cả 2 port; ghi x0 | Đúng giá trị; x0 luôn 0 |
| T4 | 3 lần reshuffle liên tiếp | Chu kỳ `S_RUN` = 64 cycle; x1..x31 không đổi; `pos` là hoán vị hợp lệ và **khác** lần trước; ít nhất một dummy được nạp giá trị mới |
| T5 | Core bận 5 cycle sau khi `hold` lên; ghi x5 trong `S_WAIT_IDLE` | RF ở yên `S_WAIT_IDLE` khi core bận; lần ghi x5 có hiệu lực |
| T6 | Ghi x9 giữa `S_RESHUF` | Lần ghi bị bỏ (x9 giữ giá trị cũ) |
| T2 | Reset bất đồng bộ giữa `S_RESHUF` | Về trạng thái reset ngay; init lại mất 46 cycle; hoán vị giống hệt lần init đầu |

**Mức SoC (Croc, `PROFILE=base`, 20 MHz):**
- `hello`: so trạng thái cuối x1..x31 và output UART với RF gốc (B0).
- CoreMark 2K performance run, `ITERATIONS = 10`: tự kiểm tra CRC so với giá trị chuẩn EEMBC, đồng thời đo `Total ticks` bằng `mcycle`.

**Công cụ:** Verilator 5.028 (lint, sim, `--timing`), GTKWave, Makefile (`make sim B=3 ND=…`).

## 3. Hardware design

### 3.1. Block diagram

```
cve2_register_file_shuffle_b3 (top)
├── u_ctrl : rf_shuffle_ctrl_b3   — FSM 5 trạng thái, bộ đếm chu kỳ, ready/hold
├── u_perm : rf_perm_gen_b3       — LFSR + rand_below + bảng pos, swap_a/swap_b
├── u_map  : rf_addr_map_b3       — đổi địa chỉ kiến trúc → vật lý (giống B2)
└── u_mem  : rf_phys_array_b3     — mảng flop + tmp, 1 write port dùng chung 3 nguồn
```

```
core_idle_i ─►┌───────────── u_ctrl ─────────────┐
              │ shuf_en fill_en mig_en mig_phase │──► rf_ready_o, rf_hold_o
              │ cnt                              │
              └───┬──────────┬──────────┬────────┘
                  ▼          ▼          ▼
CPU raddr/waddr ► u_map ◄── pos ── u_perm ──── rnd ─────────┐
                  │ *_phys, *_nil      │ swap_a, swap_b      │
                  ▼                    ▼                     ▼
CPU wdata, we ──► u_mem (mem_q, tmp_q) ──────────────────────┘ ──► rdata_a/b ─► CPU
```

| Khối | Module | Khác B2 |
|---|---|---|
| Controller | `rf_shuffle_ctrl_b3` | Thêm `S_WAIT_IDLE`, `S_RESHUF`, bộ đếm `per_q`, `phase_q`; output `mig_en`, `mig_phase`, `hold` |
| Permutation | `rf_perm_gen_b3` | `step = shuf_en | (mig_en & mig_phase)`; thêm output `swap_a = pos[i]`, `swap_b = pos[j]` |
| Address decoder | `rf_addr_map_b3` | Giống B2 |
| Physical array | `rf_phys_array_b3` | Thêm `tmp_q`; mượn read port khi `mig_en`; mux ghi ưu tiên: di chuyển dữ liệu > fill > CPU |

### 3.2. RTL design

#### 3.2.1. Danh sách file (`rtl/rtl_b3/`)

| File | Module |
|---|---|
| `rf_shuffle_ctrl_b3.sv` | Controller |
| `rf_perm_gen_b3.sv` | Permutation module |
| `rf_addr_map_b3.sv` | Address decoder |
| `rf_phys_array_b3.sv` | Physical array |
| `cve2_register_file_shuffle_b3.sv` | Top |

#### 3.2.2. `rf_shuffle_ctrl_b3`

**Parameter:** `NumArch`, `NumDummy`, `NumPhys`, `PhysAw`, `ReshufflePeriod`

| port | direct | width | mô tả |
|---|---|---|---|
| `clk_i`, `rst_ni` | in | 1 | Clock, reset (vào `S_SHUFFLE`, `cnt = NumPhys−1`) |
| `core_idle_i` | in | 1 | Core rảnh |
| `shuf_en_o` | out | 1 | Ở `S_SHUFFLE` |
| `mig_en_o` | out | 1 | Ở `S_RESHUF` |
| `mig_phase_o` | out | 1 | Phase của `S_RESHUF`: 0 = a, 1 = b |
| `fill_en_o` | out | 1 | Ở `S_FILL` (luôn 0 khi `NumDummy = 0`) |
| `cnt_o` | out | `PhysAw` | `i` (shuffle/reshuffle) hoặc `k` (fill) |
| `ready_o` | out | 1 | `S_RUN` hoặc `S_WAIT_IDLE` |
| `hold_o` | out | 1 | Khác `S_RUN` |

Tín hiệu nội bộ: `state_q` (3 bit), `cnt_q`, `phase_q`, `per_q` (`$clog2(ReshufflePeriod)` bit). Có kiểm tra lúc elaboration: `NumPhys ≥ 2`, `ReshufflePeriod ≥ 2`.

#### 3.2.3. `rf_perm_gen_b3`

| port | direct | width | mô tả |
|---|---|---|---|
| `shuf_en_i`, `fill_en_i` | in | 1 | Như B2 |
| `mig_en_i`, `mig_phase_i` | in | 1 | Reshuffle; swap `pos` và bước LFSR khi `mig_en & mig_phase` |
| `idx_i` | in | `PhysAw` | `i` |
| `pos_o` | out | `NumPhys × PhysAw` | Bảng hoán vị |
| `swap_a_o` | out | `PhysAw` | `pos[i]` |
| `swap_b_o` | out | `PhysAw` | `pos[j]` |
| `rnd_o` | out | 32 | Giá trị LFSR |

#### 3.2.4. `rf_phys_array_b3`

Thêm so với B2: các port `mig_en_i`, `mig_phase_i`, `mig_a_i`, `mig_b_i`, và thanh ghi `tmp_q` (`DataWidth` bit).

```systemverilog
rd_addr_a = mig_en_i ? mig_a_i : raddr_a_i;      // borrow read ports while the core is held
rd_addr_b = mig_en_i ? mig_b_i : raddr_b_i;
// write port: data move > fill > CPU (never active together)
if (mig_en_i)       {we, addr, data} = {1, phase ? b : a, phase ? tmp_q : mem[b]};
else if (fill_en_i) {we, addr, data} = {1, fill_addr, fill_data};
else                {we, addr, data} = {we_i, waddr_i, wdata_i};
```

Reset và ghi vẫn dùng phép replication và ghi theo index, không dùng vòng lặp generate (N6).

#### 3.2.5. Top `cve2_register_file_shuffle_b3`

Port và parameter như mục 1.4 và 1.5. Cổng ghi CPU: `we = we_a_i && !wd_nil && rf_ready_o`.

#### 3.2.6. Tích hợp vào CVE2

| File | Thay đổi |
|---|---|
| `rtl/cve2/rf_b3/` | 5 file RTL của B3 |
| `rtl/cve2/Bender.yml` | Thêm các file `rf_b3/*` |
| `rtl/cve2/cve2_core.sv` | Parameter `RfBaseline`, `RfNumDummy`; tín hiệu `rf_hold`; nhánh `RfBaseline == 3` khởi tạo B3 với `.NumDummy(RfNumDummy)`, `.ReshufflePeriod(1024)`, `.core_idle_i(~instr_valid_id)`, `.rf_hold_o(rf_hold)`; IF stage: `.id_in_ready_i(id_in_ready & ~rf_hold)`; ID stage: `.fetch_enable_i(fetch_enable_i & rf_ready)` |
| `rtl/cve2/cve2_core_tracing.sv` | Truyền `RfBaseline`, `RfNumDummy` xuống |
| `rtl/core_wrap.sv` | `.RfBaseline (3)`, `.RfNumDummy (N)` |

`rf_hold` chặn `id_in_ready` của IF stage, nên không có lệnh mới nào vào ID. Còn `fetch_enable & rf_ready` chỉ có tác dụng lúc boot, khi controller của CVE2 đang ở trạng thái `RESET`.

## 4. Verification

### 4.1. Functional

#### 4.1.1. Môi trường

- **Unit:** `tb_rf_shuffle_b3.sv`, Verilator 5.028, `make sim B=3 ND=8` (và `ND=16`) trong `register_file/`.
- **SoC:** Croc SoC `PROFILE=base`, clock 20 MHz, nạp chương trình qua JTAG. Firmware: `hello`, và CoreMark 2K performance (`-O2`, rv32i_zicsr, `ITERATIONS = 10`). Riêng CoreMark cần mở rộng SRAM lên 2 × 16 KB.

#### 4.1.2. Kết quả mức unit

| Test | Requirement | Kết quả | Bằng chứng |
|---|---|---|---|
| T1 | F5, N2 | PASS | `rf_ready_o` lên ở cycle 46; lần ghi trong lúc init bị bỏ |
| T3 | F1–F4 | PASS | x1..x31 đúng trên cả 2 port; x0 = 0 |
| T4 | F6–F8, F12, N5 | PASS | 3 lần reshuffle; chu kỳ đo được = 64 cycle; dữ liệu giữ nguyên, `pos` mới hợp lệ, dummy được làm mới |
| T5 | F9, F10 | PASS | RF ở yên `S_WAIT_IDLE` 5 cycle khi core bận; lần ghi x5 có hiệu lực |
| T6 | F11 | PASS | Lần ghi x9 trong `S_RESHUF` bị bỏ |
| T2 | N1 | PASS | Reset giữa `S_RESHUF`: init lại 46 cycle, hoán vị giống lần đầu |

Lint: `verilator --lint-only -Wall` sạch với `B=3`.

<chèn ảnh waveform: state_q, per_q, cnt_q, phase_q, rf_hold_o, rf_ready_o, core_idle_i quanh một lần reshuffle>

#### 4.1.3. Kết quả mức SoC — `hello`

| Cấu hình | Lần ready đầu tiên | Số lần `[RF] ready` | Kết thúc (ns) | UART / `HELLO_PASS` | x1..x31 = B0 |
|---|---|---|---|---|---|
| B3 ND8  | 2500 ns | 115 | 6 373 400 | ✓ | ✓ |
| B3 ND16 | 3300 ns | 113 | 6 356 750 | ✓ | ✓ |
| B3 ND32 | 4900 ns | 108 | 6 356 750 | ✓ | ✓ |

- Khoảng cách giữa 2 dòng `[RF] ready` liên tiếp là 1109–1111 cycle, đúng bằng 1024 + 85 + khoảng 1 với ND8.
- Bảng dump cuối có số dòng dummy đúng bằng ND (8 / 16 / 32), và `phys` khác với B2, chứng tỏ hoán vị đã đổi qua các lần reshuffle.
- `hello` chủ yếu chờ UART, nên phần lớn các lần reshuffle rơi vào lúc core rảnh. Vì thế nó chỉ là smoke test.

#### 4.1.4. Kết quả mức SoC — CoreMark

CoreMark tự so 3 CRC với bảng chuẩn của EEMBC (seedcrc `0xe9f5`: crclist `0xe714`, crcmatrix `0x1fd7`, crcstate `0x8e3a`). Cả 9 cấu hình B3 (3 `ReshufflePeriod` × 3 ND) đều ra đúng 3 CRC này, và không có dòng `ERROR! … crc`.

- Ở `ReshufflePeriod = 1024`, mỗi lần chạy có khoảng 10 700 lần reshuffle trong phần đo; ở `256` là khoảng 42 700 lần. Các lần reshuffle này diễn ra ngay trong lúc core đang tính toán liên tục.
- Kiểm tra chéo `crcfinal` (gộp CRC của cả 10 iteration) so với B0: <điền kết quả>.

Dòng `Errors detected` ở cuối log là do quy tắc "chạy ít nhất 10 giây" của CoreMark, không phải lỗi CRC.

### 4.2. Hiệu năng

Đo bằng `Total ticks` (`mcycle`) của CoreMark. B0 (RF gốc): 10 939 045 tick, CoreMark/MHz = 0,9142. B1 và B2 cho số tick bằng hệt B0.

| `ReshufflePeriod` | ND | Total ticks | CoreMark/MHz | Overhead đo được | Mô hình `(T_reshuf + 0,57)/P` |
|---|---|---|---|---|---|
| 256  | 8  | 14 592 846 | 0,6853 | +33,40% | 33,43% |
| 256  | 16 | 15 616 682 | 0,6403 | +42,76% | 42,80% |
| 256  | 32 | 17 664 268 | 0,5661 | +61,48% | 61,55% |
| 1024 | 8  | 11 853 310 | 0,8436 | +8,36%  | 8,36% |
| 1024 | 16 | 12 109 631 | 0,8258 | +10,70% | 10,70% |
| 1024 | 32 | 12 622 141 | 0,7923 | +15,39% | 15,39% |
| 4096 | 8  | 11 167 810 | 0,8954 | +2,09%  | 2,09% |
| 4096 | 16 | 11 231 817 | 0,8903 | +2,68%  | 2,68% |
| 4096 | 32 | 11 360 015 | 0,8803 | +3,85%  | 3,85% |

- Từ số liệu ở `P = 1024` tính ngược ra số cycle thêm vào mỗi chu kỳ: 85,58 / 109,58 / 157,55. Trừ `T_reshuf` thì còn `d ≈ 0,57` cycle chờ core rảnh, rất nhỏ vì phần lớn lệnh của CVE2 xong trong 1 cycle.
- Mô hình khớp với cả 9 điểm, sai lệch dưới 0,07 điểm phần trăm.
- Kết luận: overhead của B3 gần như không phụ thuộc chương trình. Nó tỉ lệ nghịch với `ReshufflePeriod` và tăng tuyến tính theo `T_reshuf` (tức theo `NumPhys` và `NumDummy`). Chọn `ReshufflePeriod` chính là chọn điểm cân bằng giữa an ninh (hoán vị đổi nhanh) và hiệu năng.

### 4.3. Giới hạn

- Chưa test interrupt hoặc debug request đến đúng lúc RF đang hold (`S_WAIT_IDLE` / `S_RESHUF`).
- Seed LFSR cố định: chuỗi hoán vị lặp lại sau mỗi reset.
- `RV32E = 1` chưa được test.
- `ReshufflePeriod` trong SoC được đổi bằng cách sửa trực tiếp `cve2_core.sv`, chưa đưa lên thành parameter của `core_wrap`.
- Phép đo CoreMark dùng SRAM 2 × 16 KB thay cho 2 × 2 KB của Croc gốc. Điểm CoreMark lấy từ mô phỏng RTL, ngắn hơn 10 giây, nên không phải điểm chính thức.
- Chưa có số liệu diện tích, timing và Fmax; chưa đánh giá hiệu quả an ninh.
