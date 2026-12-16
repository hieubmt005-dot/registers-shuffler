# Tích hợp Shuffled Register File (baseline 1.1) vào Croc SoC

Tài liệu mô tả cách thay register file gốc của CVE2 (`cve2_register_file_ff`) bằng register file có hoán vị ngẫu nhiên (`cve2_register_file_shuffle`, baseline 1.1) trong Croc SoC, và cách kiểm chứng sau khi tích hợp.

---

## 1. Tổng quan

Register file nằm **bên trong core CVE2**, không nằm trên OBI crossbar. Vì vậy việc tích hợp chỉ thay đổi bên trong `cve2_core`; SRAM, DMA, OBI crossbar và các peripheral giữ nguyên.

<img width="459" height="440" alt="image" src="https://github.com/user-attachments/assets/7acc8098-b89c-48d8-97f8-94b3e1c2b14f" />

**Nguyên lý:**

- Sau reset, RF chạy chuỗi khởi tạo `S_SHUFFLE → S_FILL → S_RUN` trong `(NumPhys − 1) + NumDummy` cycle, rồi mới bật `rf_ready_o`.
- Trong thời gian này core **không được dùng RF**. Ánh xạ `pos_q` đang thay đổi, nên mọi lệnh ghi đều bị mất.
- `cve2_controller` chỉ kiểm tra `fetch_enable_i` ở state `RESET` (`cve2_controller.sv`, dòng ~362). Vì vậy chỉ cần AND `fetch_enable_i` với `rf_ready` bên trong `cve2_core`: core đứng yên ở `RESET` cho đến khi RF sẵn sàng.
- **Không đổi port** của `cve2_core`, `core_wrap` hay SoC, vì `rf_ready` chỉ đi trong nội bộ core.

| Thông số | Giá trị |
|---|---|
| Chi phí khởi động | `(NumPhys − 1) + NumDummy` cycle tại reset. Với `NumDummy = 8`: 46 cycle; với `NumDummy = 31`: 92 cycle |
| Chi phí runtime | 0 cycle (không thêm stall) |
| Seed | Cố định qua parameter `LfsrSeed`, cùng một hoán vị ở mọi lần reset |

---

## 2. Danh sách file RTL

| File | Chức năng |
|---|---|
| `rf_shuffle_ctrl.sv` | FSM `S_SHUFFLE → S_FILL → S_RUN`, sinh `shuf_en`, `fill_en`, `cnt`, `ready` |
| `rf_perm_gen.sv` | LFSR Galois 32-bit, `rand_below`, swap Fisher–Yates trên bảng `pos_q` |
| `rf_addr_map.sv` | Index conversion (`xN → N−1`), tra bảng `pos`, tín hiệu `*_nil` cho x0 |
| `rf_phys_array.sv` | Mảng `NumPhys × 32` flop, 1 write port, 2 read mux |
| `cve2_register_file_shuffle.sv` | Top: port giống `cve2_register_file_ff`, thêm `rf_ready_o` |

5 file trên được đặt trong `rtl/cve2/`.

---

## 3. Các bước tích hợp

### 3.0. Tóm tắt các file cần sửa

| File | Thay đổi |
|---|---|
| `rtl/cve2/Bender.yml` | Thêm 5 file RTL vào danh sách build |
| `rtl/cve2/cve2_core.sv` | Thêm parameter `RegFileShuffle`, tín hiệu `rf_ready`, gate `fetch_enable_i`, generate chọn loại RF |
| `rtl/cve2/cve2_core_tracing.sv` | Thêm parameter `RegFileShuffle` và truyền xuống `cve2_core` |
| `rtl/core_wrap.sv` | Đặt `RegFileShuffle = 1'b1` khi instance core |

### 3.0.1. Parameter `RegFileShuffle`: tác dụng

`RegFileShuffle` là parameter **1 bit** được thêm vào `cve2_core`, dùng để chọn loại register file:

| Giá trị | Register file | `rf_ready` | Hành vi của core |
|---|---|---|---|
| `1'b0` (mặc định) | `cve2_register_file_ff` (gốc) | Nối cứng `1'b1` | Giống hệt CVE2 gốc: boot ngay sau reset |
| `1'b1` | `cve2_register_file_shuffle` | Lấy từ `rf_ready_o` của RF | Core chờ ở `RESET` đến khi RF shuffle xong, sau đó chạy bình thường |



### 3.1. File `rtl/cve2/Bender.yml`

Thêm 5 file RTL vào danh sách build:

```yaml
    # Level 0
    - cve2_pkg.sv
    - rf_addr_map.sv
    - rf_perm_gen.sv
    - rf_phys_array.sv
    - rf_shuffle_ctrl.sv
    # Level 1
    - cve2_alu.sv
    ...
    - cve2_register_file_ff.sv
    - cve2_register_file_shuffle.sv
    - cve2_wb.sv
```


### 3.2. File `rtl/cve2/cve2_core.sv`

Bốn thay đổi, theo thứ tự xuất hiện trong file.

** Danh sách parameter của module** . Thêm `RegFileShuffle` sau `XInterface`.

```systemverilog
  parameter bit          XInterface        = 1'b0,   
  parameter bit          RegFileShuffle    = 1'b0   
```

Thêm vào các file : cve2_core_tracing.sv ,cve2_core, core_wrap.sv
**Khối RF**  thay cho instance `cve2_register_file_ff` cũ). Chọn loại RF theo `RegFileShuffle`:

```systemverilog
  
    cve2_register_file_shuffle #(
      .RV32E       (RV32E),
      .DataWidth   (32),
      .WordZeroVal (32'h0),
      .NumDummy    (8),
      .LfsrSeed    (32'hACE1_2468)
    ) register_file_i (
      .clk_i      (clk_i),
      .rst_ni     (rst_ni),
      .test_en_i  (test_en_i),
      .raddr_a_i  (rf_raddr_a),
      .rdata_a_o  (rf_rdata_a),
      .raddr_b_i  (rf_raddr_b),
      .rdata_b_o  (rf_rdata_b),
      .waddr_a_i  (rf_waddr_wb),
      .wdata_a_i  (rf_wdata_wb),
      .we_a_i     (rf_we_wb),
      .rf_ready_o (rf_ready)
    );
  
```


---

## 4. Kết qủa 

### 4.1. Unit test RF (bắt buộc pass trước khi lên SoC)

```bash
cd doc/registers-shuffler/baseline1_1/register_file
make lint     # Verilator -Wall, phải sạch
make sim      # phải in *** PASS ***
make wave     # xem waveform (rf_shuffle.gtkw)
```

| Test | Kiểm tra |
|---|---|
| T1 | `rf_ready_o` lên sau đúng `(NumPhys − 1) + NumDummy` cycle; lệnh ghi lúc init bị chặn |
| T2 | `pos_q` là hoán vị hợp lệ, không gần identity; các dummy đã được nạp |
| T3 | x0 luôn đọc ra 0, ghi vào x0 không có tác dụng |
| T4 | Ghi/đọc x1..x31 qua 2 port; giá trị nằm đúng tại `mem_q[pos[r−1]]` |
| T5 | Đọc/ghi ngẫu nhiên so với golden model, gồm cả đọc-ghi cùng cycle |

Kết quả hiện tại (`NumDummy = 8`, `LfsrSeed = ACE12468`): **PASS**, init 46 cycle, 0 fixed point, 8/8 dummy khác 0.


### 4.3. Mô phỏng SoC

```bash
make PROFILE=base sim TEST=hello REBUILD_FW=1 

```
---

