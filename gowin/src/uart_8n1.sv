`timescale 1ns/1ps
module uart_rx_8n1 #(parameter integer CLKS_PER_BIT=434)(
 input wire clk, rst, rx, output reg [7:0] data,
 output reg valid, frame_error
);
 (* ASYNC_REG="TRUE" *) reg rx_meta=1'b1, rx_sync=1'b1;
 always @(posedge clk) begin rx_meta<=rx; rx_sync<=rx_meta; end
 localparam IDLE=0, START=1, DATA=2, STOP=3, RECOVER=4;
 reg [2:0] state;
 reg [$clog2(CLKS_PER_BIT+1)-1:0] count;
 reg [2:0] bit_index;
 reg [7:0] shift;
 always @(posedge clk) begin
  if(rst) begin state<=IDLE; count<=0; bit_index<=0; shift<=0; data<=0; valid<=0; frame_error<=0; end
  else begin
   valid<=0; frame_error<=0;
   case(state)
    IDLE: if(!rx_sync) begin count<=CLKS_PER_BIT/2-1; state<=START; end
    START: if(count!=0) count<=count-1'b1;
     else if(rx_sync) state<=IDLE;
     else begin count<=CLKS_PER_BIT-1; bit_index<=0; state<=DATA; end
    DATA: if(count!=0) count<=count-1'b1;
     else begin
      shift[bit_index]<=rx_sync; count<=CLKS_PER_BIT-1;
      if(bit_index==7) state<=STOP; else bit_index<=bit_index+1'b1;
     end
    STOP: if(count!=0) count<=count-1'b1;
     else if(rx_sync) begin data<=shift; valid<=1; state<=IDLE; end
     else begin frame_error<=1; state<=RECOVER; end
    RECOVER: if(rx_sync) state<=IDLE;
    default: state<=IDLE;
   endcase
  end
 end
endmodule

module uart_tx_8n1 #(parameter integer CLKS_PER_BIT=434)(
 input wire clk, rst, send, input wire [7:0] data,
 output reg tx, busy
);
 reg [9:0] shift;
 reg [3:0] bit_index;
 reg [$clog2(CLKS_PER_BIT+1)-1:0] count;
 always @(posedge clk) begin
  if(rst) begin tx<=1; busy<=0; shift<=10'h3ff; bit_index<=0; count<=0; end
  else if(!busy) begin
   tx<=1;
   if(send) begin shift<={1'b1,data,1'b0}; tx<=0; busy<=1; bit_index<=0; count<=CLKS_PER_BIT-1; end
  end else if(count!=0) count<=count-1'b1;
  else if(bit_index==9) begin busy<=0; tx<=1; end
  else begin
   shift<={1'b1,shift[9:1]}; tx<=shift[1]; bit_index<=bit_index+1'b1; count<=CLKS_PER_BIT-1;
  end
 end
endmodule
