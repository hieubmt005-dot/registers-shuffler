# Tổng hợp Design Verification — Registers Shuffler (B1 / B2 / B3)

> Phạm vi: kiểm chứng register file có hoán vị (B1 shuffle, B2 shuffle + dummy, B3 B2 + reshuffle định kỳ)
> ở 3 mức: unit (RF ), SoC (Croc + CVE2, mức cycle), formal (BMC).
> Kết quả chính: không phát hiện lỗi RTL nào ở B1–B3; hiệu lực của bộ kiểm chứng được chứng minh bằng
> mutation testing (7 mutation unit + 2 mutation SoC, tất cả đều bị bắt).

---

## 1. Mục tiêu và tổng quan

|                     | Phương pháp                                                               |
| ------------------- | ------------------------------------------------------------------------- |
| Unit test model     | Scoreboard (reference model) + constrained-random TB + regress nhiều seed |
| Assertion đếm cycle | Check dựa trên counter, nằm trong scoreboard                              |
| Test SoC mức cycle  | Scoreboard trên RF thật + handshake check + commit signature + đếm cycle  |
| Formal              | SymbiYosys BMC + witness chống vacuous                                    |





Nguyên tắc chung: **một checker duy nhất** (`rf_scoreboard`) chỉ nhìn port của RF (black-box), dùng lại ở cả 3 mức:
unit TB → SoC (gắn vào `register_file_i` thật) → formal (mỗi check trở thành `assert`).

```
              rf_scoreboard (ref model + checks + đếm cycle)
             /                     |                        \
   tb_rf_unit (random)      soc_rf_dv.svh (SoC)       rf_formal_top (solver)
   Verilator 5.028          Verilator 5.028           SymbiYosys / Yosys 0.71
```

---

## 2. Unit test model


### 2.1. `rf_scoreboard.sv

| Nhóm                | Kiểm tra                                                                                                                                  | Ghi chú                                                         |
| ------------------- | ----------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------- |
| (A) Reference model | chỉ cập nhật khi DUT nhận write: `we && ready && waddr ≠ 0 && waddr = < NumArch`                                                          | —                                                               |
| (B) Đọc             | `rdata_a/b == ref(raddr_a/b)` ở **mọi cycle** khi `rf_ready_o = 1`; x0 và địa chỉ > NumArch (RV32E) đọc ra 0                              | B1–B3                                                           |
| (C1) Latency        | Khi một đoạn busy kết thúc: độ dài = `InitCyc = (NumPhys−1)+ND` (lần đầu sau reset) hoặc `ReshCyc = 2·(NumPhys−1)+ND`                     | B1–B3                                                           |
| (C2) Period         | Khi S_RUN kết thúc: độ dài = `ReshufflePeriod`                                                                                            | B3                                                              |
| (C3) Idle handshake | Reshuffle chỉ bắt đầu nếu cycle trước `core_idle_i = 1`                                                                                   | B3                                                              |
| (C4) Hold           | `!rf_ready_o → rf_hold_o`                                                                                                                 | B3                                                              |
| (D) Coverage        | write nhận / write bị bỏ / write x0 / read-during-write / số lần init / số lần reshuffle / write trong S_WAIT_IDLE / số cycle RF chờ core | in ra ở `final`; **hole = FAIL** (tắt bằng `CheckCoverage = 0`) |

Định nghĩa dùng trong scoreboard: `busy = hold && !ready`. Các check đếm cycle dùng counter + flop trễ 1 cycle

Giá trị với cấu hình RV32I, ND = 8: InitCyc = 30 (B1), 46 (B2/B3); ReshCyc = 84 (B3);
**T_reshuf = 1 (S_WAIT_IDLE) + 84 = 85**.

### 2.2. `tb_rf_unit.sv`

| Thành phần      | Mô tả                                                                                       |
| --------------- | ------------------------------------------------------------------------------------------- |
| Chọn DUT        | `B = 1/2/3` qua generate; B1/B2 không có port hold → `hold = ~ready`                        |
| Random          | ~6 % write x0; ~25 % ghi lại thanh ghi vừa ghi; 1/8 read-during-write; 1/8 read-after-write |
| Core model (B3) | Khi RF vào S_WAIT_IDLE, core còn bận ngẫu nhiên 0–4 cycle (`core_idle = 0`)                 |
| Phase 1         | `CYCLES` cycle traffic, bắt đầu ngay trong lúc init (kiểm tra write bị bỏ)                  |
| Phase 2         | Reset bất đồng bộ tại thời điểm ngẫu nhiên giữa cycle → traffic tiếp                        |
| Sweep           | Mỗi khi `ready` vừa lên (sau init/reshuffle): đọc x0..x31 (2 thanh ghi/cycle), không write  |
| Phase 3         | Dừng đọc/ghi , sweep toàn bộ thanh ghi                                                      |

## 3. Assertion đếm cycle 

| Assertion                       | Công thức                           | Mức áp dụng       |
| ------------------------------- | ----------------------------------- | ----------------- |
| Init latency                    | `1 + (NumPhys−1) + ND + NumArch·XM` | unit, SoC, formal |
| Reshuffle latency               | `2·(NumPhys−1) + ND + NumArch·XM`   | unit, SoC, formal |
| Period                          | `ReshufflePeriod`                   | unit, SoC, formal |
| Idle handshake                  | reshuffle chỉ sau `core_idle = 1`   | unit, SoC, formal |
| Không ghi RF khi busy (core)    | `rf_we_wb → rf_ready`               | SoC               |
| Không có lệnh trong ID khi busy | `rf_ready ∨ ¬instr_valid_id`        | SoC               |
| Hold  IF ->ID                   |                                     | SoC               |






## 4. Formal verification

tham khảo : https://github.com/YosysHQ/sby/tree/main
          https://formal.org/tutorials/symbiyosys
        https://www.systemverilog.io/verification/sva-basics/
         https://github.com/YosysHQ/oss-cad-suite-build               
### 4.1. Thiết lập

| Mục           | Giá trị                                                                                                                                                                                                                               |
| ------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Cấu hình      | RV32E (15 thanh ghi), `NumDummy = 1` (B2/B3), `DataWidth = 4`, `ReshufflePeriod = 2`, `LfsrSeed = seed_i = 32'hACE1_2468`                                                                                                             |
| Input         | Tất cả input là `anyseq`: địa chỉ, data, `we`, `core_idle`, và cả reset ở bất kỳ cycle nào. Solver đóng vai core                                                                                                                      |
| Test          | (1) Mọi check của scoreboard: giá trị đọc, write bị bỏ khi busy, số cycle init/reshuffle/period, handshake `core_idle`. <br>(2) Khi `XM = 1`: invariant `a_xor_inv` (mọi entry lưu `value ^ key`), đặt trong DUT dưới `ifdef FORMAL`. |


### 4.2. Kết quả BMC 

| Task   | XOR | Độ sâu | Phạm vi                         | Kết quả  |
| ------ | --- | ------ | ------------------------------- | -------- |
| b1_bmc | 0   | 40     | init + 26 cycle tự do           | **PASS** |
| b2_bmc | 0   | 30     | init + 14 cycle                 | **PASS** |
| b3_bmc | 0   | 60     | init + 1 lần reshuffle trọn vẹn | **PASS** |
| b1_xm  | 1   | 50     | init + re-key + cycle tự do     | **PASS** |
| b2_xm  | 1   | 50     | init + re-key + cycle tự do     | **PASS** |
| b3_xm  | 1   | 90     | init + re-key + 1 lần reshuffle | **PASS** |

Ý nghĩa: trong N cycle đầu, **không tồn tại** chuỗi input nào làm vi phạm bất kỳ check nào của scoreboard . Điều này đúng kể cả khi có write lúc busy, reset giữa lúc reshuffle/re-key, hay `core_idle` tùy ý.









