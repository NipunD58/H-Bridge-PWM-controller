`default_nettype none

module tt_um_hbridge_pwm (
    input  wire [7:0] ui_in,    
    output wire [7:0] uo_out,   
    input  wire [7:0] uio_in,  
    output wire [7:0] uio_out,  
    output wire [7:0] uio_oe,   
    input  wire       ena,      
    input  wire       clk,      
    input  wire       rst_n     
);

    assign uio_out = 8'b0;
    assign uio_oe  = 8'b0;


    wire _unused = &{ena, 1'b0};

    // Unpack control inputs
    wire       dir    = uio_in[0];
    wire       brake  = uio_in[1];
    wire       en_out = uio_in[2];
    wire [3:0] dt_cfg = uio_in[6:3];
    wire       fault  = uio_in[7];

 
    reg [7:0] cnt;
    reg [7:0] duty_reg;

    always @(posedge clk) begin
        if (!rst_n) begin
            cnt      <= 8'd0;
            duty_reg <= 8'd0;
        end else begin
            cnt <= cnt + 8'd1;
            if (cnt == 8'd0) begin
                duty_reg <= ui_in;
            end
        end
    end

    wire pwm_raw    = (duty_reg == 8'd255) ? 1'b1 : (cnt < duty_reg);
    wire cycle_tick = (cnt == 8'd0);


    reg a_hi_req, a_lo_req;
    reg b_hi_req, b_lo_req;

    always @(*) begin
        if (fault || !en_out) begin

            a_hi_req = 1'b0; a_lo_req = 1'b0;
            b_hi_req = 1'b0; b_lo_req = 1'b0;
        end else if (brake) begin

            a_hi_req = 1'b0; a_lo_req = 1'b1;
            b_hi_req = 1'b0; b_lo_req = 1'b1;
        end else if (!dir) begin

            a_hi_req = pwm_raw;
            a_lo_req = ~pwm_raw;
            b_hi_req = 1'b0;
            b_lo_req = 1'b1;
        end else begin

            a_hi_req = 1'b0;
            a_lo_req = 1'b1;
            b_hi_req = pwm_raw;
            b_lo_req = ~pwm_raw;
        end
    end


    reg       ah, al;
    reg [3:0] dt_a;

    always @(posedge clk) begin
        if (!rst_n) begin
            ah   <= 1'b0;
            al   <= 1'b0;
            dt_a <= 4'd0;
        end else begin
            if (ah && !a_hi_req) begin
                ah   <= 1'b0;
                dt_a <= dt_cfg;
            end else if (al && !a_lo_req) begin
                al   <= 1'b0;
                dt_a <= dt_cfg;
            end else if (dt_a != 4'd0) begin
                ah   <= 1'b0;
                al   <= 1'b0;
                dt_a <= dt_a - 4'd1;
            end else begin
                ah   <= a_hi_req && !a_lo_req;
                al   <= a_lo_req && !a_hi_req;
            end
        end
    end

    reg       bh, bl;
    reg [3:0] dt_b;

    always @(posedge clk) begin
        if (!rst_n) begin
            bh   <= 1'b0;
            bl   <= 1'b0;
            dt_b <= 4'd0;
        end else begin
            if (bh && !b_hi_req) begin
                bh   <= 1'b0;
                dt_b <= dt_cfg;
            end else if (bl && !b_lo_req) begin
                bl   <= 1'b0;
                dt_b <= dt_cfg;
            end else if (dt_b != 4'd0) begin
                bh   <= 1'b0;
                bl   <= 1'b0;
                dt_b <= dt_b - 4'd1;
            end else begin
                bh   <= b_hi_req && !b_lo_req;
                bl   <= b_lo_req && !b_hi_req;
            end
        end
    end


    wire dt_active = (en_out && !fault) && ((!(ah || al)) || (!(bh || bl)));


    assign uo_out = {fault, cycle_tick, dt_active, pwm_raw, bl, bh, al, ah};

endmodule