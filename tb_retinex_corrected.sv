`timescale 1ns/1ps
module tb_retinex;
    parameter integer WIDTH = 64;
    parameter integer HEIGHT = 64;
    localparam integer FRAME_SIZE = WIDTH*HEIGHT;

    logic clk=0, reset, valid_in;
    logic [7:0] R_in,G_in,B_in;
    logic valid_out;
    logic [7:0] R_out,G_out,B_out,weight_debug,illumination_debug;
    logic [7:0] R_mem [0:FRAME_SIZE-1];
    logic [7:0] G_mem [0:FRAME_SIZE-1];
    logic [7:0] B_mem [0:FRAME_SIZE-1];
    integer R_file,G_file,B_file,i;

    retinex_top #(.WIDTH(WIDTH),.HEIGHT(HEIGHT),.EDGE_ENABLE(1)) DUT (
        .clk(clk),.reset(reset),.valid_in(valid_in),
        .R_in(R_in),.G_in(G_in),.B_in(B_in),.valid_out(valid_out),
        .R_out(R_out),.G_out(G_out),.B_out(B_out),
        .weight_debug(weight_debug),.illumination_debug(illumination_debug)
    );

    always #5 clk=~clk;

    initial begin
        $readmemh("R.hex",R_mem);
        $readmemh("G.hex",G_mem);
        $readmemh("B.hex",B_mem);
        R_file=$fopen("R_out.hex","w");
        G_file=$fopen("G_out.hex","w");
        B_file=$fopen("B_out.hex","w");
        reset=1; valid_in=0; R_in=0; G_in=0; B_in=0;
        repeat(3) @(negedge clk);
        reset=0;
        for (i=0;i<FRAME_SIZE;i=i+1) begin
            @(negedge clk);
            R_in=R_mem[i]; G_in=G_mem[i]; B_in=B_mem[i]; valid_in=1;
            @(posedge clk); #1;
            if (valid_out) begin
                $fwrite(R_file,"%02X\n",R_out);
                $fwrite(G_file,"%02X\n",G_out);
                $fwrite(B_file,"%02X\n",B_out);
            end
        end
        @(negedge clk); valid_in=0;
        repeat(2) begin
            @(posedge clk); #1;
            if (valid_out) begin
                $fwrite(R_file,"%02X\n",R_out);
                $fwrite(G_file,"%02X\n",G_out);
                $fwrite(B_file,"%02X\n",B_out);
            end
        end
        $fclose(R_file); $fclose(G_file); $fclose(B_file);
        $display("Retinex run complete. Expected valid output pixels: %0d",(WIDTH-2)*(HEIGHT-2));
        $finish;
    end
endmodule
