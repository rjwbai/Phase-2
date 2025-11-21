`timescale 1ns / 1ps
import buffer_pkgs::*;

module dispatch_module#(
    parameter type R  = rename_t,
    parameter type DI = dispatch_t
)(
    input  logic clk_i,
    input  logic rst_i,
        
    // From rename stage
    input  R     data_i,
    input  logic valid_prod_i,
    output logic ready_prod_o,
    
    // Optional monitor / downstream interface
    output DI    data_o,
    output logic valid_cons_o,
    input  logic ready_cons_i
);

    // Pipeline buffer between Rename and Dispatch
    R     buffer_o;
    logic buffer_valid_o;
    logic buffer_ready_i;

    pipeline_buffer #(.DEPTH (2)) u_pipe (
        .clk_i    (clk_i),
        .rst_i    (rst_i),
        .data_i   (data_i),
        .valid_in (valid_prod_i),
        .ready_in (ready_prod_o),      // backpressure to rename
        .data_out (buffer_o),
        .valid_out(buffer_valid_o),
        .ready_out(buffer_ready_i)     // driven by dispatch
    );
    
    // Physical Register File (PRF) - read rs1/rs2 values
    localparam int PREGS = 32;  // matches rename_module PHYSREG
    localparam int XLEN  = 32;

    logic [XLEN-1:0] prf_rs1_val, prf_rs2_val;

    prf #(
        .NREGS (PREGS),
        .XLEN  (XLEN)
    ) u_prf (
        .clk_i      (clk_i),
        .rst_i      (rst_i),

        // no writeback wired yet (Phase 2)
        .wb_en_i    (1'b0),
        .wb_addr_i  ('0),
        .wb_data_i  ('0),

        .rs1_i      (buffer_o.rs1),
        .rs1_used_i (1'b1),   // or add rs1_used into rename_t later
        .rs1_data_o (prf_rs1_val),

        .rs2_i      (buffer_o.rs2),
        .rs2_used_i (1'b1),
        .rs2_data_o (prf_rs2_val)
    );

    // ROB instance - allocate one entry per dispatched instruction
    localparam int ROB_DEPTH = 16;
    localparam int ROB_PTR_W = $clog2(ROB_DEPTH);

    logic rob_alloc_ready;
    logic [ROB_PTR_W-1:0] rob_chkpt_tail;
    logic [ROB_PTR_W  :0] rob_chkpt_used;
    logic                  rob_recover_i;
    logic [ROB_PTR_W-1:0]  rob_recover_tail;
    logic [ROB_PTR_W  :0]  rob_recover_used;

    assign rob_recover_i    = 1'b0;
    assign rob_recover_tail = '0;
    assign rob_recover_used = '0;

    // dispatch_fire defined later; used as alloc_valid_i
    logic dispatch_fire;

    rob_module #(
        .DEPTH(ROB_DEPTH),
        .R    (rename_t)
    ) u_rob (
        .clk_i             (clk_i),
        .rst_i             (rst_i),

        .data_i            (buffer_o),

        .alloc_valid_i     (dispatch_fire),
        .alloc_ready_o     (rob_alloc_ready),

        .alloc_has_dest_i  (buffer_o.rd_used),

        // rename_t does not carry architectural rd; drive 0 for now
        .alloc_arch_rd_i   ('0),

        // zero-extend 5-bit phys regs to 7 bits
        .alloc_dest_preg_i ({2'b00, buffer_o.rd}),
        .alloc_old_preg_i  ({2'b00, buffer_o.old_rd}),

        .alloc_is_branch_i (buffer_o.branch),
        .alloc_pc_i        (buffer_o.pc),

        .chkpt_tail_o      (rob_chkpt_tail),
        .chkpt_used_count_o(rob_chkpt_used),

        .recover_i         (rob_recover_i),
        .recover_tail_i    (rob_recover_tail),
        .recover_used_count_i(rob_recover_used)
    );

    // Build dispatch_t (RS entry) from rename_t + PRF data
    DI disp_entry;

    always_comb begin
        disp_entry = '0;

        // Reservation station bookkeeping
        disp_entry.valid = 1'b1;
        // For Phase 2, assume operands are ready now that PRF values are read
        disp_entry.ready = 1'b1;

        // Physical register indices
        disp_entry.rs1      = buffer_o.rs1;
        disp_entry.rs2      = buffer_o.rs2;
        disp_entry.rd       = buffer_o.rd;
        disp_entry.old_rd   = buffer_o.old_rd;

        // ROB tags
        disp_entry.ROB_tag       = buffer_o.ROB_tag;
        disp_entry.ROB_tag_clone = buffer_o.ROB_tag_clone;

        // Instruction info
        disp_entry.pc       = buffer_o.pc;
        disp_entry.opcode   = buffer_o.opcode;
        disp_entry.imm      = buffer_o.imm;
        disp_entry.imm_used = buffer_o.imm_used;
        disp_entry.rd_used  = buffer_o.rd_used;
        disp_entry.aluop    = buffer_o.aluop;
        disp_entry.funcU    = buffer_o.funcU;
        disp_entry.load_store_type = buffer_o.load_store_type;
        disp_entry.speculative     = buffer_o.speculative;
        disp_entry.jump     = buffer_o.jump;
        disp_entry.branch   = buffer_o.branch;

        // Operand values from PRF
        disp_entry.rs1_val  = prf_rs1_val;
        disp_entry.rs2_val  = prf_rs2_val;
    end
    
    // Reservation Stations (3 units: ALU, MEM, BRANCH)
    FUNCU which_RS;
    assign which_RS = FUNCU'(buffer_o.funcU);

    // ALU RS
    logic alu_disp_valid, alu_disp_ready;
    logic alu_issue_valid;
    DI    alu_issue_entry;

    reservation_station #(
        .RS_ENTRY_T (DI),
        .RS_DEPTH   (8)
    ) u_alu_rs (
        .clk_i        (clk_i),
        .rst_i        (rst_i),
        .disp_valid_i (alu_disp_valid),
        .disp_ready_o (alu_disp_ready),
        .disp_entry_i (disp_entry),
        .issue_valid_o(alu_issue_valid),
        .issue_ready_i(1'b0),          // hook to ALU later
        .issue_entry_o(alu_issue_entry)
    );

    // MEM / LSU RS
    logic mem_disp_valid, mem_disp_ready;
    logic mem_issue_valid;
    DI    mem_issue_entry;

    reservation_station #(
        .RS_ENTRY_T (DI),
        .RS_DEPTH   (8)
    ) u_mem_rs (
        .clk_i        (clk_i),
        .rst_i        (rst_i),
        .disp_valid_i (mem_disp_valid),
        .disp_ready_o (mem_disp_ready),
        .disp_entry_i (disp_entry),
        .issue_valid_o(mem_issue_valid),
        .issue_ready_i(1'b0),          // hook to LSU later
        .issue_entry_o(mem_issue_entry)
    );

    // BRANCH RS
    logic br_disp_valid, br_disp_ready;
    logic br_issue_valid;
    DI    br_issue_entry;

    reservation_station #(
        .RS_ENTRY_T (DI),
        .RS_DEPTH   (8)
    ) u_br_rs (
        .clk_i        (clk_i),
        .rst_i        (rst_i),
        .disp_valid_i (br_disp_valid),
        .disp_ready_o (br_disp_ready),
        .disp_entry_i (disp_entry),
        .issue_valid_o(br_issue_valid),
        .issue_ready_i(1'b0),          // hook to branch unit later
        .issue_entry_o(br_issue_entry)
    );
    
    // Dispatch steering + stall logic
    logic can_dispatch;

    always_comb begin
        alu_disp_valid = 1'b0;
        mem_disp_valid = 1'b0;
        br_disp_valid  = 1'b0;
        can_dispatch   = 1'b0;

        // We can only consider dispatching if buffer has an instr,
        // ROB has space, and downstream (valid_cons/consumer) is OK.
        if (buffer_valid_o && rob_alloc_ready && ready_cons_i) begin
            unique case (which_RS)
                ALU: begin
                    if (alu_disp_ready) begin
                        can_dispatch   = 1'b1;
                        alu_disp_valid = 1'b1;
                    end
                end
                MEM: begin
                    if (mem_disp_ready) begin
                        can_dispatch   = 1'b1;
                        mem_disp_valid = 1'b1;
                    end
                end
                BRANCH: begin
                    if (br_disp_ready) begin
                        can_dispatch   = 1'b1;
                        br_disp_valid  = 1'b1;
                    end
                end
                default: begin
                    // NOFUNC or unsupported funcU → don't dispatch
                    can_dispatch = 1'b0;
                end
            endcase
        end
    end

    // Pop from pipeline buffer when we truly dispatch
    assign buffer_ready_i = can_dispatch;

    // One instruction dispatched this cycle?
    assign dispatch_fire = buffer_valid_o && can_dispatch;

    // Outputs to "consumer" / for debugging
    assign data_o       = disp_entry;
    assign valid_cons_o = dispatch_fire;

endmodule
