// Proof boundary: the register mailbox and actual CSR payload types used by DirectDma.
module PdmaMailboxProof (
    input logic s_clk, s_rst_n, d_clk, d_rst_n,
    input logic s_valid, s_response_ready, d_ready, d_response_valid,
    input my_common_cell___RegisterBus__32::Request s_request,
    input my_common_cell___RegisterBus__32::Response d_response,
    output logic s_ready, s_response_valid, d_valid, d_response_ready,
    output my_common_cell___RegisterBus__32::Request d_request,
    output my_common_cell___RegisterBus__32::Response s_response
);
    my_common_cell_DuplexMailbox #(
        .REQUEST_TYPE(my_common_cell___RegisterBus__32::Request),
        .RESPONSE_TYPE(my_common_cell___RegisterBus__32::Response)
    ) mailbox (.*);
endmodule
