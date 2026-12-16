# Registers Shuffler — Shuffled Register File cho CVE2

## 1. Giới thiệu

Register file (RF) gốc của core CVE2 (`cve2_register_file_ff`) ánh xạ cố định: thanh ghi `xi` luôn nằm ở flop thứ `i`.
Vị trí vật lý của dữ liệu vì vậy giống nhau giữa các chip và giữa các lần boot, tạo điều kiện cho tấn công
side-channel (power/EM) nhắm vào một thanh ghi cụ thể.

Registers Shuffler thay ánh xạ cố định này bằng một **hoán vị ngẫu nhiên** giữa thanh ghi kiến trúc và vị trí vật lý.
Với CPU, RF mới vẫn là một RF RV32 bình thường: không đổi ISA, không đổi phần mềm, thay thế trực tiếp RF gốc.

## 2. Mục đích

- Thay đổi vị trí vật lý của dữ liệu bí mật (khóa, biến trung gian) theo từng lần reset hoặc theo thời gian.
- Giữ nguyên chức năng của core, đánh đổi tối thiểu về hiệu năng và tài nguyên.
- Xây dựng các baseline tăng dần để đo được chi phí và hiệu quả của từng cơ chế.

## 3. Các baseline

| Baseline | Cơ chế                                                                 |
| -------- | ---------------------------------------------------------------------- |
| B0       | RF gốc của CVE2 (tham chiếu)                                           |
| B1       | Hoán vị ngẫu nhiên (Fisher–Yates + LFSR) sau mỗi reset                 |
| B2       | B1 + thanh ghi giả (dummy) nằm lẫn trong mảng, nạp giá trị ngẫu nhiên  |
| B3       | B2 + reshuffle định kỳ khi đang chạy, dữ liệu di chuyển theo ánh xạ mới |
| XOR mask | Tùy chọn cho B1–B3: mỗi entry lưu `value ^ key`, key đổi sau mỗi lần shuffle |

## 4. Những gì đã làm

### 4.1. Thiết kế

- RTL SystemVerilog cho B1, B2, B3, mỗi baseline một bộ riêng trong `rtl/rtl_bN/`, cùng phân cấp 4 khối:
  controller (FSM), permutation generator (LFSR + Fisher–Yates), address map, physical array.
- Đường đổi địa chỉ là logic tổ hợp: B1/B2 không thêm cycle nào khi chạy, chỉ tốn 31–78 cycle khởi tạo lúc boot.
- B3 bắt tay với core (`rf_hold_o` / `core_idle_i`) để dừng core an toàn trong lúc reshuffle.
- Tích hợp vào CVE2 trong Croc SoC, chọn baseline bằng parameter lúc build.

### 4.2. Verification

Một scoreboard black-box (reference model + check đếm cycle + coverage) được dùng lại ở 3 mức:

| Mức    | Phương pháp                                                     | Kết quả                                              |
| ------ | --------------------------------------------------------------- | ---------------------------------------------------- |
| Unit   | Constrained-random TB, reset ngẫu nhiên, regression nhiều seed  | 90 cấu hình (B1–B3 × seed × XOR), PASS               |
| SoC    | Scoreboard gắn vào RF thật trong Croc, firmware `rf_stress`     | B3: 443k read check, 432 reshuffle, 0 lỗi            |
| Formal | SymbiYosys BMC, mọi input tự do (kể cả reset)                   | 6/6 task PASS, depth tới 90 cycle                    |

Hiệu lực của bộ check được xác nhận bằng mutation testing: 9/9 lỗi cài vào (7 unit, 2 SoC) đều bị bắt.
Không phát hiện lỗi RTL nào ở B1–B3.

## 5. Tài liệu chi tiết

| File                                     | Nội dung                                     |
| ---------------------------------------- | -------------------------------------------- |
| [rtl/overview.md](rtl/overview.md)       | Kiến trúc chung, FSM, số cycle, interface    |
| `rtl/rtl_bN/bN.md`                       | Thiết kế chi tiết từng baseline              |
| [dv.md](dv.md)                           | Chi tiết Design Verification                 |

## 6. Công cụ cần thiết

| Công cụ                  | Phiên bản đã dùng | Dùng cho                                        |
| ------------------------ | ----------------- | ----------------------------------------------- |
| Verilator                | 5.028             | Lint, mô phỏng unit và SoC (`make lint/unit/regress`) |
| GTKWave                  | bất kỳ            | Xem waveform (`make wave`)                      |
| OSS CAD Suite            | có Yosys 0.71     | Gồm SymbiYosys, Yosys, engine `abc` và `yices` cho formal |
| GNU Make, Bash           | bất kỳ            | Chạy các target và regression                   |
| Vivado (tùy chọn)        | 2024.2            | Tổng hợp OOC để lấy tài nguyên/timing (`make synth`) |

Môi trường đã kiểm tra: Ubuntu 22.04.
## 7. Tham khảo

**Nền tảng**

- OpenHW Group, *CVE2 RISC-V core*. https://github.com/openhwgroup/cve2
- PULP Platform, *Croc SoC*. https://github.com/pulp-platform/croc

**Ý tưởng và thuật toán**

- Cui & Balasch, "Configurable Loop Shuffling via Instruction Set Extensions", ASAP 2024.
-  D. E. Knuth, *The Art of Computer Programming, Vol. 2*, mục 3.4.2: Fisher–Yates shuffle.


**Công cụ verification**

-  Verilator. https://verilator.org
- YosysHQ, *SymbiYosys (sby)*. https://github.com/YosysHQ/sby
- YosysHQ, *OSS CAD Suite*. https://github.com/YosysHQ/oss-cad-suite-build
- *SymbiYosys tutorial*. https://formal.org/tutorials/symbiyosys
- *SVA basics*. https://www.systemverilog.io/verification/sva-basics/

## License

- `rtl/cve2/`: Apache License 2.0 (OpenHW Group, lowRISC, ETH Zurich), see `licenses/Apache-2.0.txt`.
- Croc SoC files (`rtl/core_wrap.sv`, `rtl/croc_pkg.sv`, `rtl/croc_soc.sv`, `SoC/dv/tb_croc_soc.sv`):
  Solderpad Hardware License 0.51 (ETH Zurich, University of Bologna), see `licenses/SHL-0.51.md`.
- Modified files are marked in their headers.
- Other files: © 2026 HWArch4MTD. License to be decided.
