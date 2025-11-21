`timescale 1ns / 1ns

module pipe_buffer #(
    parameter type T    = logic [31:0],
    parameter int  DEPTH = 2     // must be >= 2 with your fifo
)(
    input  logic clk_i,
    input  logic rst_i,

    // Upstream (producer) side
    input  T     data_in,
    input  logic valid_in,
    output logic ready_in,

    // Downstream (consumer) side
    output T     data_out,
    output logic valid_out,
    input  logic ready_out
);

    // Internal FIFO signals
    logic fifo_full;
    logic fifo_empty;

    // Map ready/valid to fifo controls:
    // - We can accept write when NOT full
    // - Write happens when producer asserts valid AND we are ready
    assign ready_in = !fifo_full;
    wire   do_write = valid_in && ready_in;

    // - We have valid data when NOT empty
    // - Read happens when consumer asserts ready while we have valid
    assign valid_out = !fifo_empty;
    wire   do_read   = valid_out && ready_out;

    // Instantiate your fifo
    fifo #(
        .T    (T),
        .DEPTH(DEPTH)
    ) u_fifo (
        .clk_i   (clk_i),
        .reset_i (rst_i),

        // write side
        .wdata_i (data_in),
        .wr_en_i (do_write),
        .full_o  (fifo_full),

        // read side
        .rdata_o (data_out),
        .rd_en_i (do_read),
        .empty_o (fifo_empty)
    );

endmodule
