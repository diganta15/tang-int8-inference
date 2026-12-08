`timescale 1ns/1ps
`include "/home/gowin/projects/int8_mlp/model/config.vh"
// Fixed 784 -> 64 ReLU -> 10 MLP. Eight signed INT8 MAC lanes.
// Board-independent core, not a pin-constrained Gowin project.
module mlp_core (
    input wire clk, input wire rst,
    input wire input_we, input wire [9:0] input_addr,
    input wire signed [7:0] input_data,
    input wire start,
    output reg busy, output reg done,
    output reg score_valid, output reg [3:0] score_index,
    output reg signed [31:0] score_data,
    output reg [3:0] prediction
);
    localparam IDLE=0, INIT=1, FETCH=2, MAC=3, STORE=4, FINISH=5;
    reg [2:0] state;
    reg layer;
    reg [2:0] group_id, lane_out;
    reg [9:0] k;
    reg signed [7:0] xmem [0:783];
    reg signed [7:0] hmem [0:63];
    reg [63:0] w1 [0:6271];
    reg [63:0] w2 [0:127];
    reg signed [31:0] b1 [0:63], b2 [0:15];
    reg signed [31:0] acc [0:7];
    reg signed [7:0] x_read;
    reg [63:0] w_read;
    reg signed [31:0] best;
    integer lane;
    wire [5:0] neuron = {group_id,lane_out};
    wire signed [15:0] product [0:7];
    genvar g;
    generate for (g=0;g<8;g=g+1) begin: multipliers
        assign product[g] = x_read * $signed(w_read[g*8 +: 8]);
    end endgenerate

    function automatic [7:0] hidden_quant(input signed [31:0] a);
        reg signed [32:0] rounded;
        begin
            rounded = ($signed({a[31],a}) + (33'sd1 << (`HIDDEN_SHIFT-1))) >>> `HIDDEN_SHIFT;
            if (a <= 0) hidden_quant=0;
            else if (rounded > 127) hidden_quant=127;
            else hidden_quant=rounded[7:0];
        end
    endfunction

    initial begin
        $readmemh("/home/gowin/projects/int8_mlp/model/w1.hex",w1);
        $readmemh("/home/gowin/projects/int8_mlp/model/w2.hex",w2);
        $readmemh("/home/gowin/projects/int8_mlp/model/b1.hex",b1);
        $readmemh("/home/gowin/projects/int8_mlp/model/b2.hex",b2);
    end

    // Separate synchronous ROM reads. FETCH -> MAC accounts for read latency.
    always @(posedge clk) begin
        if (state==FETCH) begin
            if (!layer) begin
                w_read <= w1[group_id*784+k];
                x_read <= xmem[k];
            end else begin
                w_read <= w2[group_id*64+k];
                x_read <= hmem[k];
            end
        end
        if (!rst && !busy && input_we && input_addr<784)
            xmem[input_addr] <= input_data;
    end

    always @(posedge clk) begin
        if (rst) begin
            state<=IDLE; busy<=0; done<=0; score_valid<=0;
            layer<=0; group_id<=0; k<=0; lane_out<=0;
            score_index<=0; score_data<=0; prediction<=0;
            best<=32'sh80000000;
            for(lane=0;lane<8;lane=lane+1) acc[lane]<=0;
        end else begin
            done<=0; score_valid<=0;
            case(state)
                IDLE: if(start) begin
                    busy<=1; layer<=0; group_id<=0;
                    best<=32'sh80000000; prediction<=0; state<=INIT;
                end
                INIT: begin
                    for(lane=0;lane<8;lane=lane+1)
                        if(!layer) acc[lane]<=b1[group_id*8+lane];
                        else acc[lane]<=b2[group_id*8+lane];
                    k<=0; state<=FETCH;
                end
                FETCH: state<=MAC;
                MAC: begin
                    for(lane=0;lane<8;lane=lane+1)
                        acc[lane]<=acc[lane]+{{16{product[lane][15]}},product[lane]};
                    if ((!layer && k==783)||(layer && k==63)) begin
                        lane_out<=0; state<=STORE;
                    end else begin k<=k+1'b1; state<=FETCH; end
                end
                STORE: begin
                    if(!layer) hmem[neuron]<=hidden_quant(acc[lane_out]);
                    else if(neuron<10) begin
                        score_valid<=1; score_index<=neuron[3:0]; score_data<=acc[lane_out];
                        // Strict greater-than keeps the lowest index on ties.
                        if(acc[lane_out]>best) begin best<=acc[lane_out]; prediction<=neuron[3:0]; end
                    end
                    if(lane_out==7) begin
                        if(!layer && group_id==7) begin layer<=1; group_id<=0; state<=INIT; end
                        else if(layer && group_id==1) state<=FINISH;
                        else begin group_id<=group_id+1'b1; state<=INIT; end
                    end else lane_out<=lane_out+1'b1;
                end
                FINISH: begin busy<=0; done<=1; state<=IDLE; end
                default: begin state<=IDLE; busy<=0; end
            endcase
        end
    end
endmodule
