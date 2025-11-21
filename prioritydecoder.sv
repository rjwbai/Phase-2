`timescale 1ns / 1ns
module prioritydecoder 
#(
    parameter WIDTH = 4
)(
    input wire [WIDTH-1:0] in,
    output logic [$clog2(WIDTH)-1:0] out,
    output logic valid
);

logic in0;
logic in1;
logic in2;
logic in3;
always_comb begin //4-2 priority decoder using purely combinational logic
    in0 = in[0];
    in1 = in[1];
    in2 = in[2];
    in3 = in[3];
    out[0] = in3 | (!in2 & in1);
    out[1]= in3 | in2;
    valid = out[1] | in1 | in0;
end
endmodule