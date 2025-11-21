`timescale 1ns / 1ps
import buffer_pkgs::*;

module rob_module#(
    parameter int DEPTH = 16,
    parameter type R = rename_t
    )(
    input  logic clk_i,
    input  logic rst_i,
    
    // rename/dispatch side info (not used yet in this skeleton)
    input  R      data_i,
    
    // allocate interface from dispatch
    input  logic        alloc_valid_i,
    output logic        alloc_ready_o,
    input  logic        alloc_has_dest_i,
    input  logic [4:0]  alloc_arch_rd_i,
    input  logic [6:0]  alloc_dest_preg_i,
    input  logic [6:0]  alloc_old_preg_i,
    input  logic        alloc_is_branch_i,
    input  logic [31:0] alloc_pc_i,
    
    // === checkpoint / recovery interface (for speculation) ===
    // snapshot these when you allocate a branch
    output logic [$clog2(DEPTH)-1:0] chkpt_tail_o,
    output logic [$clog2(DEPTH)  :0] chkpt_used_count_o,
    
    // drive these from your branch recovery logic
    input  logic                     recover_i,
    input  logic [$clog2(DEPTH)-1:0] recover_tail_i,
    input  logic [$clog2(DEPTH)  :0] recover_used_count_i
    );

    // ------------------------------------------------------------
    //  ROB entry definition (metadata only, no data)
    // ------------------------------------------------------------
    typedef struct packed {
        logic        valid;        // entry allocated
        logic        busy;         // instr in-flight (not completed yet)
        logic        has_dest;
        logic [4:0]  arch_rd;
        logic [6:0]  dest_preg;
        logic [6:0]  old_preg;
        logic        is_branch;
        logic [31:0] pc;
    } rob_entry_t;

    localparam int PTR_W = $clog2(DEPTH);

    // ROB storage
    rob_entry_t rob[DEPTH];

    // head = commit pointer (unused for now in dispatch-only)
    logic [PTR_W-1:0] head_current, head_next;

    // tail = allocate pointer
    logic [PTR_W-1:0] tail_current, tail_next;

    // number of used entries
    logic [PTR_W  :0] num_used_current, num_used_next;

    // status
    logic full, empty;

    assign full  = (num_used_current == DEPTH);
    assign empty = (num_used_current == 0);

    // dispatch can allocate when not full
    assign alloc_ready_o = !full;

    // checkpoint outputs (what you snapshot at branch dispatch)
    assign chkpt_tail_o = tail_current;
    assign chkpt_used_count_o  = num_used_current;

    // internal control for allocation
    logic       do_alloc;
    rob_entry_t alloc_entry;

    // ------------------------------------------------------------
    // Combinational next-state logic (pointers & count)
    // ------------------------------------------------------------
    always_comb begin
        // default hold
        head_next      = head_current;
        tail_next      = tail_current;
        num_used_next  = num_used_current;

        // default allocation control
        do_alloc       = 1'b0;
        alloc_entry    = '0;

        // allocation
        if (alloc_valid_i && alloc_ready_o) begin
            do_alloc = 1'b1;

            alloc_entry.valid      = 1'b1;
            alloc_entry.busy       = 1'b1;  // in-flight
            alloc_entry.has_dest   = alloc_has_dest_i;
            alloc_entry.arch_rd    = alloc_arch_rd_i;
            alloc_entry.dest_preg  = alloc_dest_preg_i;
            alloc_entry.old_preg   = alloc_old_preg_i;
            alloc_entry.is_branch  = alloc_is_branch_i;
            alloc_entry.pc         = alloc_pc_i;

            tail_next     = tail_current + 1'b1; // wraps by truncation
            num_used_next = num_used_current + 1'b1;
        end

        // TODO later: commit logic will update head_next & num_used_next
        // if (commit_en && rob[head_current].valid && !rob[head_current].busy) begin
        //     head_next     = head_current + 1'b1;
        //     num_used_next = num_used_current - 1'b1;
        // end
    end

    // ------------------------------------------------------------
    // Sequential state updates + recovery handling
    // ------------------------------------------------------------
    integer i;
    always_ff @(posedge clk_i or posedge rst_i) begin
        if (rst_i) begin
            head_current     <= '0;
            tail_current     <= '0;
            num_used_current <= '0;

            // clear all ROB entries
            for (i = 0; i < DEPTH; i++) begin
                rob[i].valid     <= 1'b0;
                rob[i].busy      <= 1'b0;
                rob[i].has_dest  <= 1'b0;
                rob[i].arch_rd   <= '0;
                rob[i].dest_preg <= '0;
                rob[i].old_preg  <= '0;
                rob[i].is_branch <= 1'b0;
                rob[i].pc        <= '0;
            end
        end
        else if (recover_i) begin
            // === RECOVERY POINTER BEHAVIOR ===
            // Restore tail & used count from checkpoint
            tail_current     <= recover_tail_i;
            num_used_current <= recover_used_count_i;

            // head_current is typically left alone: older instructions stay.
            // For a very simple design you *could* also reset head_current
            // or clear entries here if you want a full flush.

            // (optional) coarse flush example:
            // for (i = 0; i < DEPTH; i++) begin
            //     rob[i].valid <= 1'b0;
            //     rob[i].busy  <= 1'b0;
            // end
        end
        else begin
            // normal operation
            head_current     <= head_next;
            tail_current     <= tail_next;
            num_used_current <= num_used_next;

            // perform allocation write
            if (do_alloc) begin
                rob[tail_current] <= alloc_entry;
            end
        end
    end

endmodule
