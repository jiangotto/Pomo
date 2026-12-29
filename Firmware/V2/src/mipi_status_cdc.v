// Bundled-data CDC for the completed-frame status snapshot.
// The source holds status_word stable for a whole frame and toggles
// status_toggle on publication.  The destination synchronizes the toggle and
// captures word on the synchronized edge.
module mipi_status_cdc (
	input  wire        clk_dst,
	input  wire        rst_n,
	input  wire [11:0]  status_word,
	input  wire        status_toggle,
	output reg  [11:0]  status_snapshot
);
	(* ASYNC_REG = "TRUE", syn_preserve = 1 *) reg [1:0] toggle_sync;
	reg toggle_seen;
	always @(posedge clk_dst or negedge rst_n) begin
		if (!rst_n) begin
			toggle_sync     <= 2'b00;
			toggle_seen     <= 1'b0;
			status_snapshot <= 12'h400;
		end else begin
			toggle_sync <= {toggle_sync[0], status_toggle};
			if (toggle_sync[1] != toggle_seen) begin
				toggle_seen     <= toggle_sync[1];
				status_snapshot <= status_word;
			end
		end
	end
endmodule
