module retinex_top #(
    parameter integer WIDTH = 64,
    parameter integer HEIGHT = 64,
    parameter EDGE_ENABLE = 1
)(
    input  logic clk,
    input  logic reset,
    input  logic valid_in,
    input  logic [7:0] R_in,
    input  logic [7:0] G_in,
    input  logic [7:0] B_in,
    output logic valid_out,
    output logic [7:0] R_out,
    output logic [7:0] G_out,
    output logic [7:0] B_out,
    output logic [7:0] weight_debug,
    output logic [7:0] illumination_debug
);
    logic [7:0] Ln;
    logic [7:0] p00,p01,p02,p10,p11,p12,p20,p21,p22;
    logic window_valid;
    logic [7:0] F;
    logic [7:0] enhanced_R, enhanced_G, enhanced_B;
    logic [7:0] weight_comb, illum_comb;

    // Delay RGB by WIDTH+1 valid pixels so it aligns with p11,
    // the center of the 3x3 illumination window.
    logic [7:0] r_delay [0:WIDTH];
    logic [7:0] g_delay [0:WIDTH];
    logic [7:0] b_delay [0:WIDTH];
    integer k;

    always_comb begin
        if (R_in >= G_in && R_in >= B_in) Ln = R_in;
        else if (G_in >= B_in)             Ln = G_in;
        else                               Ln = B_in;
    end

    line_buffer_3x3 #(.WIDTH(WIDTH), .HEIGHT(HEIGHT)) u_line_buffer (
        .clk(clk), .reset(reset), .valid_in(valid_in), .pixel_in(Ln),
        .p00(p00), .p01(p01), .p02(p02),
        .p10(p10), .p11(p11), .p12(p12),
        .p20(p20), .p21(p21), .p22(p22),
        .window_valid(window_valid)
    );

    gaussian3x3 u_gaussian (
        .p00(p00), .p01(p01), .p02(p02),
        .p10(p10), .p11(p11), .p12(p12),
        .p20(p20), .p21(p21), .p22(p22),
        .filtered(F)
    );

    edge_aware_retinex #(.EDGE_ENABLE(EDGE_ENABLE)) u_retinex (
        .R(r_delay[WIDTH]), .G(g_delay[WIDTH]), .B(b_delay[WIDTH]),
        .Ln(p11), .F(F), .L_left(p10), .L_up(p01),
        .R_out(enhanced_R), .G_out(enhanced_G), .B_out(enhanced_B),
        .weight_out(weight_comb), .modified_illumination(illum_comb)
    );

    always_ff @(posedge clk) begin
        if (reset) begin
            for (k = 0; k <= WIDTH; k = k + 1) begin
                r_delay[k] <= 8'd0;
                g_delay[k] <= 8'd0;
                b_delay[k] <= 8'd0;
            end
            valid_out         <= 1'b0;
            R_out             <= 8'd0;
            G_out             <= 8'd0;
            B_out             <= 8'd0;
            weight_debug      <= 8'd0;
            illumination_debug<= 8'd0;
        end else begin
            valid_out <= window_valid;
            if (valid_in) begin
                r_delay[0] <= R_in;
                g_delay[0] <= G_in;
                b_delay[0] <= B_in;
                for (k = 1; k <= WIDTH; k = k + 1) begin
                    r_delay[k] <= r_delay[k-1];
                    g_delay[k] <= g_delay[k-1];
                    b_delay[k] <= b_delay[k-1];
                end
            end
            if (window_valid) begin
                R_out <= enhanced_R;
                G_out <= enhanced_G;
                B_out <= enhanced_B;
                weight_debug <= weight_comb;
                illumination_debug <= illum_comb;
            end
        end
    end
endmodule
