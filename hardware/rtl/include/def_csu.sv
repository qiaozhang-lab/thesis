/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-27 16:29:02
 * @LastEditTime: 2026-04-05 00:49:20
 * @LastEditors: Qiao Zhang
 * @Description: Control and Status Unit (CSU) register and configuration definitions.
 *        Defines the hardware register map for task scheduling and memory management.
 * @FilePath: /thesis/hardware/rtl/include/def_csu.sv
 */

`ifndef DEF_CSU
`define DEF_CSU

package def_csu;

    /**
     * @brief CSU Configuration Structure (Packed)
     * This struct represents the memory-mapped configuration registers for the accelerator.
     */
    typedef struct packed {
        // ---------------------------------------------------------------------
        // Global Control & Status [0x00]
        // ---------------------------------------------------------------------
        // [0]: START     - Trigger execution
        // [1]: MODE      - Execution mode (e.g., CONV vs FC)
        // [2]: SKEW      - Enable systolic skewing logic
        // [3]: IC_LOOP   - Input channel loop enable
        // [4]: POOL_EN   - Enable pooling unit
        // [6:5]: POOL_TYPE - 00: Max, 01: Avg, etc.
        // [7]: WB_EXT_EN - Enable write-back to external DRAM
        logic [7:0]  gctrl;

        // ---------------------------------------------------------------------
        // Task Hierarchy & Iteration Limits [0x08 - 0x0C]
        // ---------------------------------------------------------------------
        logic [15:0] compute_num;    // Total compute iterations required for the current tile
        logic [15:0] tile_num;       // Total number of tiles in the current layer
        logic [15:0] ic_num;         // Total number of input channels (IC)

        // ---------------------------------------------------------------------
        // Hardware Masking & Bank Selection [0x10 - 0x14]
        // ---------------------------------------------------------------------
        logic [15:0] row_mask;       // 16-bit mask for weight rows
        logic [22:0] col_mask;       // 23-bit mask for IFMap and Bias columns
        logic [1:0]  ifmap_sel;      // IFMap buffer bank cluster selection (Ping-pong)
        logic [1:0]  ofmap_sel;      // OFMap buffer bank cluster selection
        logic [1:0]  dma_sel;        // DMA source/destination selection
        logic        bias_sel;       // Bias buffer selection

        // ---------------------------------------------------------------------
        // L2 Global Buffer Base Addresses [0x20 - 0x28]
        // ---------------------------------------------------------------------
        logic [31:0] ifmap_base;     // L2 base address for Input Feature Maps
        logic [31:0] wgt_base;       // L2 base address for Weights
        logic [31:0] bias_base;      // L2 base address for Biases

        // ---------------------------------------------------------------------
        // Layer Geometry & Fetch Parameters [0x30 - 0x3C]
        // ---------------------------------------------------------------------
        logic [7:0]  k_w, k_h;       // Kernel dimensions (Width/Height)
        logic [7:0]  tile_w, tile_h; // Tile dimensions (Width/Height)
        logic [31:0] fc_len;         // Cycle count for Fully-Connected layers
        logic [31:0] win_fetch_len;  // Data length for a single-channel weight fetch

        // ---------------------------------------------------------------------
        // External Memory Write-Back (DMA) Parameters [0x48 - 0x54]
        // ---------------------------------------------------------------------
        logic [31:0] wb_ext_saddr;   // External DRAM start address for write-back
        logic [31:0] wb_ext_istride; // Inter-image stride (offset between feature maps)
        logic [31:0] wb_ext_lstride; // Line stride (offset between rows in DRAM)
        logic [15:0] activate_row;   // Number of valid rows to write back
        logic [15:0] activate_col;   // Number of valid columns to write back
    } csu_cfg_t;

endpackage

// Export package to global scope
import def_csu::*;

`endif // DEF_CSU
