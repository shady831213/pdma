+incdir+${PDMA_TB_ROOT}
-f ${PDMA_VIP_ROOT}/amba.f
${PDMA_TB_ROOT}/tb/control_if.sv
${PDMA_TB_ROOT}/tb/generated/contract_records.sv
-f ${PDMA_VIP_ROOT}/package.f
${PDMA_TB_ROOT}/env/package.sv
${PDMA_TB_ROOT}/tests/package.sv
${PDMA_TB_ROOT}/tb/clock_domain.sv
${PDMA_TB_ROOT}/checkers/lifecycle.sv
${PDMA_TB_ROOT}/tb/bindings.sv
${PDMA_TB_ROOT}/env/coverage/pipeline_timing.sv
${PDMA_TB_ROOT}/env/coverage/axi_activity.sv
${PDMA_TB_ROOT}/tb/register_port.sv
${PDMA_TB_ROOT}/tb/dut.sv
${PDMA_TB_ROOT}/tb/top.sv
