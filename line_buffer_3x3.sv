// -----------------------------------------------------------------------------
// line_buffer_3x3.sv  -  raster stream -> 3x3 illumination window + centre RGB
//
// * Input  : one pixel (R,G,B) per valid_in cycle, raster order, WIDTH x HEIGHT.
//            valid_in may have gaps (blanking / bubbles).
// * Output : a registered 3x3 window of Ln = max(R,G,B)  (w00..w22, w11 = centre)
//            plus the RGB of the centre pixel, aligned with it, and win_valid.
//
// FULL_FRAME = 1 : one output per input pixel (WIDTH*HEIGHT = 4096 for 64x64).
//                  Missing taps at the frame border are replaced by edge
//                  replication (coordinate clamping).  After the last input
//                  pixel the block generates WIDTH+1 internal "flush" ticks;
//                  `busy` is high during them and valid_in must be 0 then
//                  (vertical blanking is normally much longer than this).
// FULL_FRAME = 0 : only fully valid windows, (WIDTH-2)*(HEIGHT-2) = 3844 outputs
//                  for 64x64.  No flush needed (the last window is completed by
//                  the last real pixel).  The border must be restored outside.
//
// Memory: line1 = 32 bit {R,G,B,Ln} (previous row, gives the centre RGB for free,
//         so no WIDTH-deep RGB shift register is needed), line2 = 8 bit Ln.
//         Both are simple-dual-port, synchronous read -> M9K/M10K friendly.
//         For 720 wide: 720*(32+8) = 28.8 kbit (~4 M9K).
//
// Alignment: the window centre (row-1, col-1) lags the newest pixel (row,col)
//            by exactly WIDTH+1 pixels; the centre RGB is read from line1 at
//            the same moment as the centre Ln, so RGB and Ln can never drift.
// -----------------------------------------------------------------------------
module line_buffer_3x3 #(
    parameter integer WIDTH      = 64,
    parameter integer HEIGHT     = 64,
    parameter integer FULL_FRAME = 1
)(
    input  logic       clk,
    input  logic       reset,          // synchronous, active high
    input  logic       valid_in,
    input  logic [7:0] r_in,
    input  logic [7:0] g_in,
    input  logic [7:0] b_in,

    output logic       busy,           // flushing the last WIDTH+1 centres
    output logic       win_valid,
    output logic [7:0] w00, w01, w02,
    output logic [7:0] w10, w11, w12,
    output logic [7:0] w20, w21, w22,
    output logic [7:0] c_r, c_g, c_b   // RGB of the centre pixel (w11)
);
    localparam integer COL_W = $clog2(WIDTH);
    localparam integer ROW_W = $clog2(HEIGHT + 2);   // rows 0..HEIGHT+1 (flush rows)
    localparam integer FL_W  = $clog2(WIDTH + 1);

    localparam [COL_W-1:0] COL_LAST = WIDTH - 1;
    localparam [ROW_W-1:0] ROW_LAST = HEIGHT - 1;
    localparam [FL_W-1:0]  FL_LAST  = WIDTH;          // flush_cnt value of the (W+1)-th flush tick

    function automatic logic [7:0] max3(input logic [7:0] a, b, c);
        if (a >= b && a >= c) max3 = a;
        else if (b >= c)      max3 = b;
        else                  max3 = c;
    endfunction

    // ------------------------------------------------------------------
    // Stage 0 : position counters of the NEWEST pixel (+ flush generator)
    // ------------------------------------------------------------------
    logic [COL_W-1:0] ncol;
    logic [ROW_W-1:0] nrow;
    logic             flushing;
    logic [FL_W-1:0]  flush_cnt;

    wire tick = valid_in | flushing;
    assign busy = flushing;

    always_ff @(posedge clk) begin
        if (reset) begin
            ncol <= '0;  nrow <= '0;  flushing <= 1'b0;  flush_cnt <= '0;
        end else if (tick) begin
            if (FULL_FRAME != 0 && flushing && flush_cnt == FL_LAST) begin
                // W+1-th flush tick done: frame finished
                ncol <= '0;  nrow <= '0;  flushing <= 1'b0;  flush_cnt <= '0;
            end else begin
                if (flushing) flush_cnt <= flush_cnt + 1'b1;
                if (FULL_FRAME != 0 && !flushing &&
                    ncol == COL_LAST && nrow == ROW_LAST) begin
                    flushing  <= 1'b1;                   // last real pixel
                    flush_cnt <= '0;
                end
                if (ncol == COL_LAST) begin
                    ncol <= '0;
                    if (FULL_FRAME == 0 && nrow == ROW_LAST) nrow <= '0;
                    else                                     nrow <= nrow + 1'b1;
                end else begin
                    ncol <= ncol + 1'b1;
                end
            end
        end
    end

    // ------------------------------------------------------------------
    // Stage 0 registers + line memories (synchronous read, address = ncol)
    // ------------------------------------------------------------------
    (* ramstyle = "no_rw_check" *) logic [31:0] line1 [0:WIDTH-1];
    (* ramstyle = "no_rw_check" *) logic [7:0]  line2 [0:WIDTH-1];

    integer i;
    initial begin
        for (i = 0; i < WIDTH; i = i + 1) begin
            line1[i] = 32'd0;
            line2[i] = 8'd0;
        end
    end

    logic             tick_d;
    logic [23:0]      px_d;
    logic [COL_W-1:0] ncol_d;
    logic [ROW_W-1:0] nrow_d;
    logic [31:0]      rd1;       // line1[col] of the tick_d pixel  (previous row)
    logic [7:0]       rd2;       // line2[col] of the tick_d pixel  (two rows up)

    wire [7:0] ln_px = max3(px_d[23:16], px_d[15:8], px_d[7:0]);

    always_ff @(posedge clk) begin
        // reads use the CURRENT column, writes use the DELAYED column -> never the
        // same address in the same cycle (no read-during-write ambiguity)
        rd1 <= line1[ncol];
        rd2 <= line2[ncol];
        if (tick_d) begin
            line1[ncol_d] <= {px_d, ln_px};
            line2[ncol_d] <= rd1[7:0];
        end
    end

    always_ff @(posedge clk) begin
        if (reset) tick_d <= 1'b0;
        else       tick_d <= tick;
        px_d   <= valid_in ? {r_in, g_in, b_in} : 24'd0;
        ncol_d <= ncol;
        nrow_d <= nrow;
    end

    // ------------------------------------------------------------------
    // Stage 1 : window shift registers (advance only on real/flush ticks)
    //   column 2 = newest column, column 0 = oldest
    // ------------------------------------------------------------------
    logic [7:0]  t0, t1, t2;         // top    row  (Ln)
    logic [31:0] m2q, m1q;           // middle row  {R,G,B,Ln}   (m1q = centre)
    logic [7:0]  m0;                 // middle row  Ln
    logic [7:0]  b0, b1, b2;         // bottom row  (Ln)
    logic        wv;
    logic [COL_W-1:0] wcol;
    logic [ROW_W-1:0] wrow;

    always_ff @(posedge clk) begin
        if (reset) wv <= 1'b0;
        else       wv <= tick_d;
        wcol <= ncol_d;
        wrow <= nrow_d;
        if (tick_d) begin
            t2 <= rd2;       t1 <= t2;        t0 <= t1;
            m2q <= rd1;      m1q <= m2q;      m0 <= m1q[7:0];
            b2 <= ln_px;     b1 <= b2;        b0 <= b1;
        end
    end

    // ------------------------------------------------------------------
    // Stage 2 : centre coordinates, border replication, output registers
    // ------------------------------------------------------------------
    integer cc, cr, wrow_i, wcol_i;
    logic   le, re, te, be, vcen;
    logic [7:0] tl, tc, tr, ml, mc, mr, bl, bc, br;

    always_comb begin
        wrow_i = wrow;                      // zero-extended to 32 bit signed
        wcol_i = wcol;
        if (wcol_i == 0) begin              // newest pixel is column 0 -> centre is the
            cc = WIDTH - 1;                 // last column of the row before the previous one
            cr = wrow_i - 2;
        end else begin
            cc = wcol_i - 1;
            cr = wrow_i - 1;
        end

        if (FULL_FRAME != 0) begin
            vcen = (cr >= 0) && (cr <= HEIGHT-1);
            le = (cc == 0);        re = (cc == WIDTH-1);
            te = (cr == 0);        be = (cr == HEIGHT-1);
        end else begin
            vcen = (cr >= 1) && (cr <= HEIGHT-2) && (cc >= 1) && (cc <= WIDTH-2);
            le = 1'b0; re = 1'b0; te = 1'b0; be = 1'b0;
        end

        // left / right columns (replicate the centre column at the frame edge)
        tl = le ? t1 : t0;            tc = t1;            tr = re ? t1 : t2;
        ml = le ? m1q[7:0] : m0;      mc = m1q[7:0];      mr = re ? m1q[7:0] : m2q[7:0];
        bl = le ? b1 : b0;            bc = b1;            br = re ? b1 : b2;
    end

    always_ff @(posedge clk) begin
        if (reset) win_valid <= 1'b0;
        else       win_valid <= wv & vcen;

        // top / bottom rows (replicate the middle row at the frame edge)
        w00 <= te ? ml : tl;   w01 <= te ? mc : tc;   w02 <= te ? mr : tr;
        w10 <= ml;             w11 <= mc;             w12 <= mr;
        w20 <= be ? ml : bl;   w21 <= be ? mc : bc;   w22 <= be ? mr : br;

        c_r <= m1q[31:24];
        c_g <= m1q[23:16];
        c_b <= m1q[15:8];
    end
endmodule
