// -----------------------------------------------------------------------------
// edge_aware_retinex.sv  -  edge-aware, colour-preserving Retinex gain stage
//                           NO lookup tables / NO files: gain is computed in logic.
//                           (6 pipeline stages, 1 pixel / clock)
//
// Per pixel (Ln = max(R,G,B) of the centre pixel, F = 3x3 Gaussian of Ln):
//
//  R1  diff = |Ln-F|          edge = |Ln-L|+|Ln-R|+|Ln-U|+|Ln-D|
//  R2  w    = sat255( (diff<<DIFF_SHIFT) + (edge>>EDGE_SHIFT) )      [0..255]
//      Fm   = (w*Ln + (256-w)*F + 128) >> 8                          [illumination]
//        flat area  : w~0    -> Fm ~ F  (smooth illumination, strong correction)
//        edge/light : w large-> Fm ~ Ln (follows the pixel: no halo, lamp not boosted)
//  R3  Fg    = HL_PROTECT ? max(Fm,Ln) : Fm
//      ratio = floor(255*256 / max(Fg,1))        (divider)   = (255/Fg) in Q8
//      clip  = floor(255*256 / Ln)               (divider)   largest gain keeping Ln*gain <= 255
//  R4  gain  = isqrt(ratio << 8)                 (integer square root)
//            = sqrt(255/Fg) in Q8  -> a gamma = 0.5 tone curve, limited to [1.0, GMAX]
//  R5  gain_s = 256 + ((gain-256)*strength >> 8)   strength 0..256 (256 = full)
//      gain_e = min(gain_s, clip)
//  R6  out_c  = sat255( (c*gain_e + 128) >> 8 )  for c in R,G,B -- SAME gain for all
//                                                 three channels => hue preserved
// Q8 means 256 = 1.0.
// -----------------------------------------------------------------------------
module edge_aware_retinex #(
    parameter integer DIFF_SHIFT  = 1,
    parameter integer EDGE_SHIFT  = 1,
    parameter integer EDGE_ENABLE = 1,
    parameter integer HL_PROTECT  = 1,
    parameter integer GMAX_Q8     = 1024      // maximum gain in Q8 (1024 = 4.0x); 256..4095
)(
    input  logic        clk,
    input  logic        reset,
    input  logic        in_valid,
    input  logic [7:0]  R, G, B,              // centre pixel
    input  logic [7:0]  Ln,                   // centre illumination  (= max(R,G,B))
    input  logic [7:0]  F,                    // Gaussian illumination
    input  logic [7:0]  L_left, L_right, L_up, L_down,
    input  logic [8:0]  strength,             // 0..256, 256 = full enhancement

    output logic        out_valid,
    output logic [7:0]  R_out, G_out, B_out,
    output logic [7:0]  weight_out,           // w   (aligned with R_out)
    output logic [7:0]  illumination_out,     // Fm
    output logic [11:0] gain_out              // final Q8 gain
);
    localparam [15:0] K255 = 16'd65280;       // 255 * 256

    function automatic logic [7:0] absd(input logic [7:0] a, b);
        absd = (a >= b) ? (a - b) : (b - a);
    endfunction

    // Integer square root, 24-bit radicand -> 12-bit root (digit-by-digit,
    // fully unrolled by the synthesis tool; constant loop bounds).
    function automatic logic [11:0] isqrt24(input logic [23:0] x);
        logic [25:0] rem, trial;
        logic [11:0] root;
        integer i;
        begin
            rem  = 26'd0;
            root = 12'd0;
            for (i = 11; i >= 0; i = i - 1) begin
                rem   = {rem[23:0], x[2*i +: 2]};
                trial = {12'b0, root, 2'b01};
                if (rem >= trial) begin
                    rem  = rem - trial;
                    root = {root[10:0], 1'b1};
                end else begin
                    root = {root[10:0], 1'b0};
                end
            end
            isqrt24 = root;
        end
    endfunction

    // ---------------- R1 ----------------
    logic        v1;
    logic [7:0]  diff1, Ln1, F1, R1, G1, B1;
    logic [9:0]  edge1;

    always_ff @(posedge clk) begin
        if (reset) v1 <= 1'b0; else v1 <= in_valid;
        diff1 <= absd(Ln, F);
        edge1 <= {2'b0, absd(Ln, L_left)} + {2'b0, absd(Ln, L_right)}
               + {2'b0, absd(Ln, L_up)}   + {2'b0, absd(Ln, L_down)};
        Ln1 <= Ln;  F1 <= F;  R1 <= R;  G1 <= G;  B1 <= B;
    end

    // ---------------- R2 : edge-aware weight and illumination ----------------
    logic [11:0] wsum2;
    logic [7:0]  w2n;
    logic [15:0] blend2;
    logic [8:0]  winv2;
    logic        v2;
    logic [7:0]  w2, Fm2, Ln2, R2, G2, B2;

    always_comb begin
        wsum2 = ({4'b0, diff1} << DIFF_SHIFT);
        if (EDGE_ENABLE != 0) wsum2 = wsum2 + ({2'b0, edge1} >> EDGE_SHIFT);
        w2n    = (wsum2 > 12'd255) ? 8'd255 : wsum2[7:0];
        // weights w and (256-w) sum to exactly 256 -> unbiased
        winv2  = 9'd256 - {1'b0, w2n};
        blend2 = ({8'b0, w2n} * {8'b0, Ln1}) + ({7'b0, winv2} * {8'b0, F1}) + 16'd128;
    end

    always_ff @(posedge clk) begin
        if (reset) v2 <= 1'b0; else v2 <= v1;
        w2  <= w2n;
        Fm2 <= blend2[15:8];
        Ln2 <= Ln1;  R2 <= R1;  G2 <= G1;  B2 <= B1;
    end

    // ---------------- R3 : dividers ----------------
    logic [7:0]  Fg2, Fg2d;
    logic [15:0] ratio3, clip3_full;
    logic        v3;
    logic [11:0] clip3;
    logic [7:0]  w3, Fm3, R3, G3, B3;

    always_comb begin
        Fg2  = (HL_PROTECT != 0 && Ln2 > Fm2) ? Ln2 : Fm2;
        Fg2d = (Fg2 == 8'd0) ? 8'd1 : Fg2;                  // avoid divide by zero
        clip3_full = (Ln2 == 8'd0) ? 16'd4095 : (K255 / {8'b0, Ln2});
    end

    always_ff @(posedge clk) begin
        if (reset) v3 <= 1'b0; else v3 <= v2;
        ratio3 <= K255 / {8'b0, Fg2d};                      // (255/Fg) in Q8, 256..65280
        clip3  <= (clip3_full > 16'd4095) ? 12'd4095 : clip3_full[11:0];
        w3 <= w2;  Fm3 <= Fm2;  R3 <= R2;  G3 <= G2;  B3 <= B2;
    end

    // ---------------- R4 : square root -> gain ----------------
    logic [11:0] sq4;
    logic        v4;
    logic [11:0] gain4, clip4;
    logic [7:0]  w4, Fm4, R4, G4, B4;

    always_comb begin
        sq4 = isqrt24({ratio3, 8'b0});                      // sqrt(ratio_q8 * 256) = sqrt(255/Fg) in Q8
    end

    always_ff @(posedge clk) begin
        if (reset) v4 <= 1'b0; else v4 <= v3;
        gain4 <= (sq4 < 12'd256) ? 12'd256 :
                 (sq4 > GMAX_Q8[11:0]) ? GMAX_Q8[11:0] : sq4;
        clip4 <= clip3;
        w4 <= w3;  Fm4 <= Fm3;  R4 <= R3;  G4 <= G3;  B4 <= B3;
    end

    // ---------------- R5 : strength + colour-preserving clip ----------------
    logic [11:0] gd5;
    logic [20:0] gm5;
    logic [12:0] gs5;
    logic        v5;
    logic [11:0] ge5;
    logic [7:0]  w5, Fm5, R5, G5, B5;

    always_comb begin
        gd5 = gain4 - 12'd256;                              // gain >= 1.0 guaranteed above
        gm5 = {9'b0, gd5} * {12'b0, strength};
        gs5 = 13'd256 + {1'b0, gm5[19:8]};
    end

    always_ff @(posedge clk) begin
        if (reset) v5 <= 1'b0; else v5 <= v4;
        ge5 <= (gs5 > {1'b0, clip4}) ? clip4 : gs5[11:0];
        w5 <= w4;  Fm5 <= Fm4;  R5 <= R4;  G5 <= G4;  B5 <= B4;
    end

    // ---------------- R6 : apply the same gain to R,G,B ----------------
    logic [20:0] pr6, pg6, pb6;

    always_comb begin
        pr6 = {13'b0, R5} * {9'b0, ge5} + 21'd128;
        pg6 = {13'b0, G5} * {9'b0, ge5} + 21'd128;
        pb6 = {13'b0, B5} * {9'b0, ge5} + 21'd128;
    end

    always_ff @(posedge clk) begin
        if (reset) out_valid <= 1'b0; else out_valid <= v5;
        R_out <= (pr6[20:8] > 13'd255) ? 8'd255 : pr6[15:8];
        G_out <= (pg6[20:8] > 13'd255) ? 8'd255 : pg6[15:8];
        B_out <= (pb6[20:8] > 13'd255) ? 8'd255 : pb6[15:8];
        weight_out       <= w5;
        illumination_out <= Fm5;
        gain_out         <= ge5;
    end
endmodule
