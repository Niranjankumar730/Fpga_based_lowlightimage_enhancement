// -----------------------------------------------------------------------------
// gaussian3x3.sv  -  3x3 Gaussian  [1 2 1; 2 4 2; 1 2 1] / 16   (combinational)
//
// Change vs. v1: the result is ROUNDED (+8 before >>4) instead of truncated.
// Truncation biased the illumination estimate low by ~0.5 LSB, which on a dark
// image (typical V ~ 10..30) is a 2..5 % error and fed straight into the gain.
// -----------------------------------------------------------------------------
module gaussian3x3 (
    input  logic [7:0] p00, p01, p02,
    input  logic [7:0] p10, p11, p12,
    input  logic [7:0] p20, p21, p22,
    output logic [7:0] filtered
);
    // max sum = 16*255 = 4080 (12 bit); +8 rounding = 4088 -> still 12 bit
    logic [11:0] sum;

    always_comb begin
        sum =  {4'b0, p00} + ({4'b0, p01} << 1) +  {4'b0, p02}
            + ({4'b0, p10} << 1) + ({4'b0, p11} << 2) + ({4'b0, p12} << 1)
            +  {4'b0, p20} + ({4'b0, p21} << 1) +  {4'b0, p22}
            + 12'd8;
        filtered = sum[11:4];
    end
endmodule
