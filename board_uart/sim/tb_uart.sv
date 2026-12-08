`timescale 1ns/1ps
module tb_uart;
 parameter integer CPB=8;
 localparam BIT_NS=CPB*20;
 reg clk=0, reset_btn=0, rx=1;
 wire tx;
 always #10 clk=~clk;
 mlp_uart_top #(.CLK_HZ(CPB*115200),.BAUD(115200),
  .RX_TIMEOUT_CLKS(CPB*40),.RESET_HOLD_CLKS(16)) dut(clk,reset_btn,rx,tx);
 reg [7:0] pixels[0:1567], expected_pred[0:1];
 reg [31:0] expected_scores[0:19];
 reg [7:0] got[0:44];
 integer starts=0;
 always @(posedge clk) if(dut.start) starts=starts+1;
 task send_byte(input [7:0] b);
  integer k;
  begin
   rx=0; #(BIT_NS);
   for(k=0;k<8;k=k+1) begin rx=b[k]; #(BIT_NS); end
   rx=1; #(BIT_NS);
  end
 endtask
 task receive_byte(output [7:0] b);
  integer k;
  begin
   @(negedge tx); #(BIT_NS/2);
   if(tx!==0) $fatal(1,"TX start bit");
   for(k=0;k<8;k=k+1) begin #(BIT_NS); b[k]=tx; end
   #(BIT_NS); if(tx!==1) $fatal(1,"TX stop bit");
  end
 endtask
 task receive_reply(input integer n);
  integer k; reg [7:0] sum;
  begin
   for(k=0;k<n;k=k+1) receive_byte(got[k]);
   if(got[0]!==8'h5a || got[1]!==8'ha5) $fatal(1,"Response header");
   sum=0;
   for(k=2;k<n-1;k=k+1) sum=sum+got[k];
   if(got[n-1]!==sum) $fatal(1,"Response checksum");
   #(BIT_NS*2);
  end
 endtask
 task ping;
  begin
   fork
    begin send_byte(8'ha5); send_byte(8'h5a); send_byte(0); send_byte(0); end
    receive_reply(4);
   join
   if(got[2]!==0) $fatal(1,"Ping status");
  end
 endtask
 task image_request(input integer index, input integer corrupt);
  integer k; reg [7:0] sum;
  begin
   send_byte(8'ha5); send_byte(8'h5a); send_byte(1); sum=1;
   for(k=0;k<784;k=k+1) begin send_byte(pixels[index*784+k]); sum=sum+pixels[index*784+k]; end
   send_byte(sum ^ (corrupt ? 8'h01 : 8'h00));
  end
 endtask
 task inference(input integer index);
  integer j; reg [31:0] value;
  begin
   fork image_request(index,0); receive_reply(45); join
   if(got[2]!==1 || got[3]!==expected_pred[index]) $fatal(1,"Prediction/status");
   for(j=0;j<10;j=j+1) begin
    value={got[7+4*j],got[6+4*j],got[5+4*j],got[4+4*j]};
    if(value!==expected_scores[index*10+j]) $fatal(1,"Score %0d mismatch: got %h expected %h",j,value,expected_scores[index*10+j]);
   end
  end
 endtask
 integer s;
 initial begin
  $readmemh("board_uart/build/uart_x.hex",pixels);
  $readmemh("board_uart/build/uart_scores.hex",expected_scores);
  $readmemh("board_uart/build/uart_pred.hex",expected_pred);
  #2000;
  ping();
  inference(0); inference(1);
  s=starts;
  fork image_request(0,1); receive_reply(4); join
  if(got[2]!==8'he1 || starts!=s) $fatal(1,"Bad checksum launched inference");
  fork
   begin send_byte(8'ha5);send_byte(8'h5a);send_byte(1);send_byte(99);end
   receive_reply(4);
  join
  if(got[2]!==8'he2 || starts!=s) $fatal(1,"Timeout handling");
  ping();
  fork
   begin
    send_byte(8'ha5);send_byte(8'h5a);send_byte(1);
    rx=0; #(BIT_NS*11); rx=1;
   end
   receive_reply(4);
  join
  if(got[2]!==8'he2 || starts!=s) $fatal(1,"Framing error handling");
  ping();
  fork
   begin send_byte(8'ha5);send_byte(8'h5a);send_byte(8'h77);end
   receive_reply(4);
  join
  if(got[2]!==8'he3) $fatal(1,"Unknown command");
  ping();
  send_byte(8'ha5);send_byte(8'h5a);send_byte(1);send_byte(33);
  reset_btn=1; #2000; reset_btn=0; #2000;
  ping(); inference(0);
  if(starts!=3) $fatal(1,"Unexpected inference count %0d",starts);
  $display("PASS: UART CPB=%0d: ping, 3 bit-exact inferences, bad checksum, timeout, framing error, unknown command, reset recovery",CPB);
  $finish;
 end
 initial begin #(BIT_NS*50000); $fatal(1,"Test watchdog"); end
endmodule
