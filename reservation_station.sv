`timescale 1ns / 1ns
import buffer_pkgs::*;

module reservation_station #(
    parameter type RS_ENTRY_T,       // must be provided on instantiation
    parameter int  RS_DEPTH = 8
)(
    input  logic      clk_i,
    input  logic      rst_i,

    // From dispatch
    input  logic      disp_valid_i,
    output logic      disp_ready_o,
    input  RS_ENTRY_T disp_entry_i,

    // To execution unit
    output logic      issue_valid_o,
    input  logic      issue_ready_i,
    output RS_ENTRY_T issue_entry_o
);
    RS_ENTRY_T entries [RS_DEPTH];

    logic [RS_DEPTH-1:0] valid_vec;
    logic [RS_DEPTH-1:0] ready_vec;

    always_comb begin
        for (int i = 0; i < RS_DEPTH; i++) begin
            valid_vec[i] = entries[i].valid;
            ready_vec[i] = entries[i].ready;
        end
    end

    // -------- Dispatch side: free slot --------
    logic [RS_DEPTH-1:0] free_mask;
    assign free_mask = ~valid_vec;

    logic [$clog2(RS_DEPTH)-1:0] free_idx;
    logic                        have_free;

    prioritydecoder #(.WIDTH(RS_DEPTH)) u_dec_free (
        .in   (free_mask),
        .out  (free_idx),
        .valid(have_free)
    );

    assign disp_ready_o = have_free;
    wire do_insert = disp_valid_i && disp_ready_o;

    // -------- Issue side: ready instruction --------
    logic [RS_DEPTH-1:0] issue_mask;
    assign issue_mask = valid_vec & ready_vec;

    logic [$clog2(RS_DEPTH)-1:0] issue_idx;
    logic                        have_issue;

    prioritydecoder #(.WIDTH(RS_DEPTH)) u_dec_issue (
        .in   (issue_mask),
        .out  (issue_idx),
        .valid(have_issue)
    );

    assign issue_valid_o = have_issue;
    assign issue_entry_o = entries[issue_idx];

    wire do_issue = issue_valid_o && issue_ready_i;

    // -------- Sequential storage --------
    always_ff @(posedge clk_i or posedge rst_i) begin
        if (rst_i) begin
            for (int i = 0; i < RS_DEPTH; i++) begin
                entries[i]       <= '0;
                entries[i].valid <= 1'b0;
                entries[i].ready <= 1'b0;
            end
        end else begin
            if (do_insert) begin
                entries[free_idx]       <= disp_entry_i;
                entries[free_idx].valid <= 1'b1;
                // entries[free_idx].ready comes from disp_entry_i.ready
            end

            if (do_issue) begin
                entries[issue_idx].valid <= 1'b0;
            end
        end
    end

endmodule
