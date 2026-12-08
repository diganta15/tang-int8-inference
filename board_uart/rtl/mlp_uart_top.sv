`timescale 1ns/1ps
// Primer 25K 52300 + Dock 60033. 50 MHz, UART 115200 8N1.
module mlp_uart_top #(
 parameter integer CLK_HZ=50000000,
 parameter integer BAUD=115200,
 parameter integer RX_TIMEOUT_CLKS=25000000,
 parameter integer RESET_HOLD_CLKS=65536
)(input wire clk, reset_btn, uart_rx, output wire uart_tx);
 localparam integer CPB=(CLK_HZ+BAUD/2)/BAUD;
 (* ASYNC_REG="TRUE" *) reg button_meta=0, button_sync=0;
 reg [$clog2(RESET_HOLD_CLKS+1)-1:0] reset_count=0;
 wire rst=(reset_count<RESET_HOLD_CLKS);
 always @(posedge clk) begin
  button_meta<=reset_btn; button_sync<=button_meta;
  if(button_sync) reset_count<=0;
  else if(reset_count<RESET_HOLD_CLKS) reset_count<=reset_count+1'b1;
 end
 wire [7:0] rx_byte;
 wire rx_valid, rx_error, tx_busy;
 reg [7:0] tx_byte;
 reg tx_send;
 uart_rx_8n1 #(.CLKS_PER_BIT(CPB)) receiver(clk,rst,uart_rx,rx_byte,rx_valid,rx_error);
 uart_tx_8n1 #(.CLKS_PER_BIT(CPB)) transmitter(clk,rst,tx_send,tx_byte,uart_tx,tx_busy);
 reg input_we, start;
 reg [9:0] input_addr;
 reg signed [7:0] input_data;
 wire busy, done, score_valid;
 wire [3:0] score_index, prediction;
 wire signed [31:0] score_data;
 mlp_core core(.clk(clk),.rst(rst),.input_we(input_we),.input_addr(input_addr),
  .input_data(input_data),.start(start),.busy(busy),.done(done),
  .score_valid(score_valid),.score_index(score_index),.score_data(score_data),.prediction(prediction));
 localparam SYNC1=0,SYNC2=1,CMD=2,PAYLOAD=3,CHECK=4,RUN=5,
  SUM=6,SEND=7,ACCEPT=8,DRAIN=9;
 reg [3:0] state;
 reg [7:0] command, rx_sum, tx_sum;
 reg [9:0] received;
 reg [$clog2(RX_TIMEOUT_CLKS+1)-1:0] timeout_count;
 reg [7:0] reply [0:44];
 reg [5:0] reply_length, tx_index, sum_index;
 wire receiving=(state==SYNC2 || state==CMD || state==PAYLOAD || state==CHECK);
 // reply: 5A A5 status [prediction, 10 little-endian signed scores] sum8
 always @(posedge clk) begin
  if(rst) begin
   state<=SYNC1; input_we<=0; start<=0; input_addr<=0; input_data<=0;
   tx_send<=0; tx_byte<=0; command<=0; rx_sum<=0; received<=0;
   timeout_count<=0; tx_sum<=0; reply_length<=4; tx_index<=0; sum_index<=2;
   reply[0]<=8'h5a; reply[1]<=8'ha5;
  end else begin
   input_we<=0; start<=0; tx_send<=0;
   if(!receiving || rx_valid) timeout_count<=0;
   else if(timeout_count<RX_TIMEOUT_CLKS-1) timeout_count<=timeout_count+1'b1;
   // Abandon incomplete/badly framed requests; never infer from partial input.
   if(receiving && (rx_error || (!rx_valid && timeout_count==RX_TIMEOUT_CLKS-1))) begin
    reply[2]<=8'he2; reply_length<=4; sum_index<=2; tx_sum<=0; state<=SUM;
   end else case(state)
    SYNC1: if(rx_valid && rx_byte==8'ha5) state<=SYNC2;
    SYNC2: if(rx_valid) begin
     if(rx_byte==8'h5a) state<=CMD;
     else if(rx_byte!=8'ha5) state<=SYNC1;
    end
    CMD: if(rx_valid) begin
     command<=rx_byte; rx_sum<=rx_byte; received<=0;
     if(rx_byte==0) state<=CHECK;
     else if(rx_byte==1) state<=PAYLOAD;
     else begin reply[2]<=8'he3; reply_length<=4; sum_index<=2; tx_sum<=0; state<=SUM; end
    end
    PAYLOAD: if(rx_valid) begin
     input_we<=1; input_addr<=received; input_data<=rx_byte;
     rx_sum<=rx_sum+rx_byte;
     if(received==783) state<=CHECK; else received<=received+1'b1;
    end
    CHECK: if(rx_valid) begin
     if(rx_byte!=rx_sum) begin
      reply[2]<=8'he1; reply_length<=4; sum_index<=2; tx_sum<=0; state<=SUM;
     end else if(command==0) begin
      reply[2]<=0; reply_length<=4; sum_index<=2; tx_sum<=0; state<=SUM;
     end else begin start<=1; state<=RUN; end
    end
    RUN: begin
     if(score_valid) begin
      reply[4+{score_index,2'b00}]<=score_data[7:0];
      reply[5+{score_index,2'b00}]<=score_data[15:8];
      reply[6+{score_index,2'b00}]<=score_data[23:16];
      reply[7+{score_index,2'b00}]<=score_data[31:24];
     end
     if(done) begin
      reply[2]<=1; reply[3]<={4'b0,prediction}; reply_length<=45;
      sum_index<=2; tx_sum<=0; state<=SUM;
     end
    end
    SUM: if(sum_index==reply_length-1) begin
     reply[sum_index]<=tx_sum; tx_index<=0; state<=SEND;
    end else begin tx_sum<=tx_sum+reply[sum_index]; sum_index<=sum_index+1'b1; end
    SEND: if(!tx_busy) begin tx_byte<=reply[tx_index]; tx_send<=1; state<=ACCEPT; end
    ACCEPT: if(tx_busy) state<=DRAIN;
    DRAIN: if(!tx_busy) begin
     if(tx_index==reply_length-1) state<=SYNC1;
     else begin tx_index<=tx_index+1'b1; state<=SEND; end
    end
    default: state<=SYNC1;
   endcase
  end
 end
endmodule
