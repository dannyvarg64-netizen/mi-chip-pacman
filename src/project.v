`default_nettype none

module tt_um_pacman_asic (
    input  wire [7:0] ui_in,    // [0]=Up, [1]=Down, [2]=Left, [3]=Right, [4]=Reset juego
    output wire [7:0] uo_out,   // Salidas VGA (Tiny VGA Pmod)
    input  wire [7:0] uio_in,   // IOs entrada (no usados)
    output wire [7:0] uio_out,  // uio_out[0] = Audio PWM
    output wire [7:0] uio_oe,   // Habilitación de salida para uio
    input  wire       ena,      // Siempre 1 cuando el diseño está activo
    input  wire       clk,      // Reloj base: 25.175 MHz (VGA 640x480)
    input  wire       rst_n     // Reset global activo en bajo
);

    assign uio_oe       = 8'b0000_0001;
    assign uio_out[7:1] = 7'b0;
    wire _unused        = &{ena, uio_in, ui_in[7:5], 1'b0};

    // =========================================================================
    // 1. GENERADOR DE SINCRONIZACIÓN VGA (640x480 @ 60Hz con reloj 25.175MHz)
    // =========================================================================
    reg [9:0] h_count;
    reg [9:0] v_count;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            h_count <= 10'd0;
            v_count <= 10'd0;
        end else begin
            if (h_count == 10'd799) begin
                h_count <= 10'd0;
                if (v_count == 10'd524)
                    v_count <= 10'd0;
                else
                    v_count <= v_count + 10'd1;
            end else begin
                h_count <= h_count + 10'd1;
            end
        end
    end

    wire hsync        = ~((h_count >= 10'd656) && (h_count < 10'd752));
    wire vsync        = ~((v_count >= 10'd490) && (v_count < 10'd492));
    wire video_active = (h_count < 10'd640) && (v_count < 10'd480);
    wire frame_tick   = (h_count == 10'd0) && (v_count == 10'd480);

    // Cuadrícula de 20x15 celdas (cada celda mide 32x32 píxeles)
    wire [4:0] grid_x = h_count[9:5]; // 0 a 19
    wire [3:0] grid_y = v_count[8:5]; // 0 a 14
    wire [4:0] sub_x  = h_count[4:0]; // 0 a 31 dentro de la celda
    wire [4:0] sub_y  = v_count[4:0]; // 0 a 31 dentro de la celda

    // =========================================================================
    // 2. ROM COMBINACIONAL DEL LABERINTO (20x15, simétrico horizontalmente)
    // =========================================================================
    function is_wall;
        input [4:0] gx;
        input [3:0] gy;
        reg [4:0] sym_x;
        reg [9:0] row_bits;
        begin
            sym_x = (gx > 5'd9) ? (5'd19 - gx) : gx;
            case (gy)
                4'd0:  row_bits = 10'b1111111111;
                4'd1:  row_bits = 10'b1000000001;
                4'd2:  row_bits = 10'b1011011101;
                4'd3:  row_bits = 10'b1011000000;
                4'd4:  row_bits = 10'b1000011011;
                4'd5:  row_bits = 10'b1110111000;
                4'd6:  row_bits = 10'b0000000010; // Túnel lateral
                4'd7:  row_bits = 10'b1110101110;
                4'd8:  row_bits = 10'b1000100000;
                4'd9:  row_bits = 10'b1011101111;
                4'd10: row_bits = 10'b1000000001;
                4'd11: row_bits = 10'b1011011101;
                4'd12: row_bits = 10'b1001000000;
                4'd13: row_bits = 10'b1000011101;
                4'd14: row_bits = 10'b1111111111;
                default: row_bits = 10'b1111111111;
            endcase
            is_wall = row_bits[9 - sym_x];
        end
    endfunction

    // =========================================================================
    // 3. MEMORIA DE PUNTOS (Pellets) Y LÓGICA DEL JUEGO (60 FPS)
    // =========================================================================
    reg [19:0] dots [0:14];
    reg [4:0]  pac_x;
    reg [3:0]  pac_y;
    reg [1:0]  pac_dir; // 0:Right, 1:Left, 2:Up, 3:Down

    reg [4:0]  ghost_x;
    reg [3:0]  ghost_y;

    reg [3:0]  move_timer;
    reg [4:0]  sound_timer;
    reg        game_over;

    reg [4:0] next_px;
    reg [3:0] next_py;
    always @(*) begin
        next_px = pac_x;
        next_py = pac_y;
        if (ui_in[0])      next_py = pac_y - 4'd1; // Up
        else if (ui_in[1]) next_py = pac_y + 4'd1; // Down
        else if (ui_in[2]) next_px = (pac_x == 5'd0)  ? 5'd19 : pac_x - 5'd1; // Left + Túnel
        else if (ui_in[3]) next_px = (pac_x == 5'd19) ? 5'd0  : pac_x + 5'd1; // Right + Túnel
    end

    integer r, c;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n || ui_in[4]) begin
            pac_x       <= 5'd9;
            pac_y       <= 4'd12;
            pac_dir     <= 2'd0;
            ghost_x     <= 5'd9;
            ghost_y     <= 4'd6;
            move_timer  <= 4'd0;
            sound_timer <= 5'd0;
            game_over   <= 1'b0;
            for (r = 0; r < 15; r = r + 1) begin
                for (c = 0; c < 20; c = c + 1) begin
                    dots[r][c] <= ~is_wall(c[4:0], r[3:0]);
                end
            end
        end else if (frame_tick) begin
            if (sound_timer > 5'd0)
                sound_timer <= sound_timer - 5'd1;

            if (!game_over) begin
                move_timer <= move_timer + 4'd1;
                if (move_timer == 4'd10) begin
                    move_timer <= 4'd0;

                    if (ui_in[0])      pac_dir <= 2'd2;
                    else if (ui_in[1]) pac_dir <= 2'd3;
                    else if (ui_in[2]) pac_dir <= 2'd1;
                    else if (ui_in[3]) pac_dir <= 2'd0;

                    if (!is_wall(next_px, next_py)) begin
                        pac_x <= next_px;
                        pac_y <= next_py;
                        if (dots[next_py][next_px]) begin
                            dots[next_py][next_px] <= 1'b0;
                            sound_timer <= 5'd6;
                        end
                    end

                    // IA del Fantasma perseguidor
                    if ((ghost_x < pac_x) && !is_wall(ghost_x + 5'd1, ghost_y))
                        ghost_x <= ghost_x + 5'd1;
                    else if ((ghost_x > pac_x) && !is_wall(ghost_x - 5'd1, ghost_y))
                        ghost_x <= ghost_x - 5'd1;
                    else if ((ghost_y < pac_y) && !is_wall(ghost_x, ghost_y + 4'd1))
                        ghost_y <= ghost_y + 4'd1;
                    else if ((ghost_y > pac_y) && !is_wall(ghost_x, ghost_y - 4'd1))
                        ghost_y <= ghost_y - 4'd1;
                end

                if ((pac_x == ghost_x) && (pac_y == ghost_y)) begin
                    game_over   <= 1'b1;
                    sound_timer <= 5'd25;
                end
            end
        end
    end

    // =========================================================================
    // 4. GENERADOR DE AUDIO PWM
    // =========================================================================
    reg [15:0] audio_cnt;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            audio_cnt <= 16'd0;
        else
            audio_cnt <= audio_cnt + 16'd1;
    end
    assign uio_out[0] = (sound_timer > 5'd0) ? (game_over ? audio_cnt[15] : audio_cnt[13]) : 1'b0;

    // =========================================================================
    // 5. RENDERIZADO DE PÍXELES RGB EN TIEMPO REAL
    // =========================================================================
    wire in_pac_cell   = (grid_x == pac_x)   && (grid_y == pac_y);
    wire in_ghost_cell = (grid_x == ghost_x) && (grid_y == ghost_y);

    wire signed [5:0] dx = {1'b0, sub_x} - 6'sd16;
    wire signed [5:0] dy = {1'b0, sub_y} - 6'sd16;
    wire [11:0] dist_sq  = (dx * dx) + (dy * dy);
    wire mouth_open      = move_timer[3];

    reg in_mouth;
    always @(*) begin
        in_mouth = 1'b0;
        if (mouth_open) begin
            case (pac_dir)
                2'd0: in_mouth = (dx > 0) && (dy > -dx) && (dy < dx);
                2'd1: in_mouth = (dx < 0) && (dy > dx)  && (dy < -dx);
                2'd2: in_mouth = (dy < 0) && (dx > dy)  && (dx < -dy);
                2'd3: in_mouth = (dy > 0) && (dx > -dy) && (dx < dy);
            endcase
        end
    end

    wire draw_pac   = in_pac_cell && (dist_sq <= 12'd144) && !in_mouth && !game_over;
    wire draw_ghost = in_ghost_cell && (sub_x >= 5'd6) && (sub_x <= 5'd25) && (sub_y >= 5'd4) && (sub_y <= 5'd28);
    wire draw_dot   = (grid_y < 4'd15) && (grid_x < 5'd20) && dots[grid_y][grid_x] &&
                      (sub_x >= 5'd13) && (sub_x <= 5'd18) && (sub_y >= 5'd13) && (sub_y <= 5'd18);
    wire draw_wall  = is_wall(grid_x, grid_y);

    reg [1:0] R, G, B;
    always @(*) begin
        if (!video_active) begin
            {R, G, B} = 6'b00_00_00;
        end else if (draw_pac) begin
            {R, G, B} = 6'b11_11_00; // Amarillo
        end else if (draw_ghost) begin
            {R, G, B} = 6'b11_00_00; // Rojo
        end else if (draw_wall) begin
            if (sub_x < 5'd3 || sub_x > 5'd28 || sub_y < 5'd3 || sub_y > 5'd28)
                {R, G, B} = 6'b00_01_11; // Borde azul neón
            else
                {R, G, B} = 6'b00_00_01; // Interior azul oscuro
        end else if (draw_dot) begin
            {R, G, B} = 6'b11_10_01; // Punto
        end else begin
            {R, G, B} = 6'b00_00_00; // Fondo negro
        end
    end

    // Mapeo oficial de pines del Tiny VGA Pmod
    assign uo_out = {hsync, B[0], G[0], R[0], vsync, B[1], G[1], R[1]};

endmodule
