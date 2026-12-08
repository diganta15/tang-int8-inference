`timescale 1ns/1ps
module tb_mlp;
    parameter CASES=40;
    reg clk=0; always #10 clk=~clk;
    reg rst=1,input_we=0,start=0;
    reg [9:0] input_addr=0;
    reg signed [7:0] input_data=0;
    wire busy,done,score_valid;
    wire [3:0] score_index,prediction;
    wire signed [31:0] score_data;
    mlp_core dut(.*);
    reg [7:0] inputs[0:CASES*784-1], hidden[0:CASES*64-1], predictions[0:CASES-1];
    reg [31:0] scores[0:CASES*10-1];
    integer c,i,cycles,count;
    initial begin
        $readmemh("build/inputs.hex",inputs); $readmemh("build/hidden.hex",hidden);
        $readmemh("build/scores.hex",scores); $readmemh("build/predictions.hex",predictions);
        repeat(3) @(negedge clk); rst=0;
        if(dut.hidden_quant(-32'sd1)!==8'd0 || dut.hidden_quant(32'sh80000000)!==8'd0)
            $fatal(1,"ReLU boundary failed");
        if(dut.hidden_quant((32'sd1<<(`HIDDEN_SHIFT-1))-1)!==8'd0 ||
           dut.hidden_quant(32'sd1<<(`HIDDEN_SHIFT-1))!==8'd1)
            $fatal(1,"Rounding boundary failed");
        if(dut.hidden_quant(32'sh7fffffff)!==8'd127)
            $fatal(1,"Saturation boundary failed");
        // Abort an in-flight inference with reset; memories intentionally retain data.
        start=1; @(negedge clk); start=0;
        repeat(20) @(negedge clk); rst=1; @(negedge clk);
        if(busy!==0 || done!==0 || score_valid!==0) $fatal(1,"Reset failed");
        rst=0;
        for(c=0;c<CASES;c=c+1) begin
            for(i=0;i<784;i=i+1) begin
                input_we=1; input_addr=i; input_data=inputs[c*784+i]; @(negedge clk);
            end
            input_we=0; start=1; @(negedge clk); start=0;
            count=0; cycles=0;
            while(!done && cycles<20000) begin
                @(negedge clk); cycles=cycles+1;
                // Commands while busy must be ignored.
                if(cycles==30) begin start=1; input_we=1; input_addr=0; input_data=99; end
                if(cycles==31) begin start=0; input_we=0; end
                if(score_valid) begin
                    if(score_index!==count || score_data!==scores[c*10+count])
                        $fatal(1,"case %0d score %0d got %0d expected %0d",c,count,score_data,$signed(scores[c*10+count]));
                    count=count+1;
                end
            end
            if(!done || busy || count!=10) $fatal(1,"Timeout/protocol case %0d",c);
            for(i=0;i<64;i=i+1)
                if(dut.hmem[i]!==hidden[c*64+i]) $fatal(1,"Hidden mismatch case %0d neuron %0d",c,i);
            if(prediction!==predictions[c][3:0]) $fatal(1,"Prediction mismatch");
            @(negedge clk);
            if(done || score_valid) $fatal(1,"done/valid must pulse");
        end
        $display("PASS: %0d images, all hidden activations and logits bit-exact; reset, busy and repeated starts checked. Last inference: %0d cycles.",CASES,cycles);
        $finish;
    end
    initial begin #20000000; $fatal(1,"Global timeout"); end
endmodule
