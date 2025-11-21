`timescale 1ns / 1ns
import buffer_pkgs::*;

module rename_module #(
    parameter type D = decode_t,
    parameter type R = rename_t
) (
    input  logic clk_i,
    input  logic rst_i,

    // From decode (producer)
    input  D     data_i,
    input  logic valid_prod_i,
    output logic ready_prod_o,
    
    // To ROB / issue (consumer)
    output R     data_o,
    input  logic ready_cons_i,
    output logic valid_cos_o
);

    // ----------------------------
    // Parameters / local constants
    // ----------------------------
    localparam int AREG    = 32;         // architectural regs x0..x31
    localparam int PREG_W  = 5;          // matches rename_t [4:0]
    localparam int PHYSREG = 32;         // for now, same as arch; widen later
    localparam int COUNT_W = $clog2(PHYSREG) + 1;

    localparam int ROB_DEPTH = 16;
    localparam int ROB_W     = 4;        // matches rename_t.ROB_tag

    // ----------------------------
    // RAT (map table) + checkpoint
    // ----------------------------
    logic [PREG_W-1:0] rat    [0:AREG-1];
    logic [PREG_W-1:0] rat_cp [0:AREG-1];
    integer i;

    // ----------------------------
    // Free list interface
    // ----------------------------
    logic              alloc_en;
    logic              alloc_done;
    logic [PREG_W-1:0] alloc_index;
    logic              freelist_empty;
    logic [COUNT_W-1:0] freelist_free_count;
    logic [PREG_W-1:0] free_index_dummy;  // not used in rename

    // Free-list speculation (checkpoint outputs, recover inputs)
    logic [PREG_W-1:0]  fl_chkpt_head;
    logic [COUNT_W-1:0] fl_chkpt_free_count;

    logic               fl_recover_i;
    logic [PREG_W-1:0]  fl_recover_head_i;
    logic [COUNT_W-1:0] fl_recover_free_count_i;

    // For now, we are not actually recovering free list inside this module.
    // Later, ROB will drive these on mispredict.
    assign fl_recover_i            = 1'b0;
    assign fl_recover_head_i       = '0;
    assign fl_recover_free_count_i = '0;

    // Instantiate free list (using 32 phys regs to match [4:0])
    free_list_fifo #(
        .PHYSREG(PHYSREG),
        .AREG   (AREG)
    ) freelist (
        .clk_i                (clk_i),
        .rst_i                (rst_i),

        .alloc_en_i           (alloc_en),
        .alloc_done_o         (alloc_done),
        .alloc_index_o        (alloc_index),

        .free_en_i            (1'b0),             // commit/ROB will drive this later
        .free_index_o         (free_index_dummy),

        .empty_o              (freelist_empty),
        .free_count           (freelist_free_count),

        .chkpt_head_o         (fl_chkpt_head),
        .chkpt_free_count_o   (fl_chkpt_free_count),

        .recover_i            (fl_recover_i),
        .recover_head_i       (fl_recover_head_i),
        .recover_free_count_i (fl_recover_free_count_i)
    );

    // ----------------------------
    // ROB tag counter + checkpoint
    // ----------------------------
    logic [ROB_W-1:0] rob_tag_q, rob_tag_d;
    logic [ROB_W-1:0] rob_tag_cp;

    // ----------------------------
    // Rename control / datapath
    // ----------------------------
    logic instr_fire;
    logic needs_dest;

    logic [PREG_W-1:0] rs1_phys, rs2_phys;
    logic [PREG_W-1:0] rd_old_phys, rd_new_phys;

    // Needs a new physical dest register?
    assign needs_dest = data_i.rdUsed && (data_i.rd != 5'd0);

    // Backpressure / handshake:
    // we can accept a new instr iff:
    //  - consumer is ready
    //  - and either we don't need a dest OR free list is not empty
    assign ready_prod_o = ready_cons_i && (!needs_dest || !freelist_empty);

    // Instruction passes through rename this cycle when:
    assign instr_fire   = valid_prod_i && ready_prod_o;

    // Free-list allocation fires only when:
    //  - instruction is actually moving through rename
    //  - and it needs a dest
    assign alloc_en     = instr_fire && needs_dest;

    // Consumer output valid only when instruction fires
    assign valid_cos_o  = instr_fire;

    // ----------------------------
    // RAT lookup (architectural -> physical)
    // ----------------------------
    always_comb begin
        rs1_phys    = rat[data_i.rs1];
        rs2_phys    = rat[data_i.rs2];
        rd_old_phys = rat[data_i.rd];
        rd_new_phys = alloc_index;   // new phys from free list
    end

    // ----------------------------
    // RAT + RAT checkpoint behavior
    // ----------------------------
    always_ff @(posedge clk_i or posedge rst_i) begin
        if (rst_i) begin
            // Init: arch reg i maps to phys reg i
            for (i = 0; i < AREG; i++) begin
                rat[i]    <= PREG_W'(i);
                rat_cp[i] <= PREG_W'(i);
            end
        end
        else begin
            // Normal rename map update
            if (instr_fire && needs_dest) begin
                rat[data_i.rd] <= rd_new_phys;
            end

            // Take a map-table checkpoint when a branch is renamed
            if (instr_fire && data_i.branch) begin
                for (i = 0; i < AREG; i++) begin
                    rat_cp[i] <= rat[i];
                end
            end

            // Later, on mispredict, you'd have something like:
            // if (recover_i) begin
            //     for (i = 0; i < AREG; i++) begin
            //         rat[i] <= rat_cp[i];
            //     end
            // end
        end
    end

    // ----------------------------
    // ROB tag counter + checkpoint
    // ----------------------------
    always_comb begin
        rob_tag_d = rob_tag_q;
        if (instr_fire) begin
            rob_tag_d = rob_tag_q + ROB_W'(1);
        end
    end

    always_ff @(posedge clk_i or posedge rst_i) begin
        if (rst_i) begin
            rob_tag_q  <= '0;
            rob_tag_cp <= '0;
        end else begin
            rob_tag_q <= rob_tag_d;

            // Checkpoint ROB tag when a branch is renamed
            if (instr_fire && data_i.branch) begin
                rob_tag_cp <= rob_tag_q;
            end

            // Later, on mispredict, you'd also restore rob_tag_q from rob_tag_cp
            // if (recover_i) rob_tag_q <= rob_tag_cp;
        end
    end

    // ----------------------------
    // Build rename_t output
    // ----------------------------
    always_ff @(posedge clk_i or posedge rst_i) begin
        if (rst_i) begin
            data_o <= '0;
        end else if (instr_fire) begin
            // Physical registers
            data_o.rs1    <= rs1_phys;
            data_o.rs2    <= rs2_phys;
            data_o.old_rd <= rd_old_phys;
            data_o.rd     <= needs_dest ? rd_new_phys : 5'd0;

            // ROB tags
            data_o.ROB_tag       <= rob_tag_q;
            data_o.ROB_tag_clone <= rob_tag_cp;

            // Core instruction info
            data_o.pc       <= data_i.pc;
            data_o.imm      <= data_i.imm;
            data_o.imm_used <= data_i.immUsed;
            data_o.rd_used  <= data_i.rdUsed;
            data_o.aluop    <= data_i.aluop;
            data_o.funcU    <= data_i.funcU;
            data_o.jump     <= data_i.jump;
            data_o.branch   <= data_i.branch;

            // Load/store type encoding:
            //   lsType:   1=word, 0=byte/half
            //   loadStore:1=load, 0=store
            // You defined load_store_type as [1:0], so we can pack these:
            data_o.load_store_type <= {data_i.loadStore, data_i.lsType};

            // Speculation flag
            data_o.speculative <= data_i.spec;

            // opcode: decode_t currently doesn't have it;
            // set to zero or extend decode_t to carry opcode if needed.
            data_o.opcode <= 7'b0;
        end
    end

endmodule
