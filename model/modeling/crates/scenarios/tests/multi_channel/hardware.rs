//! Hardware receives memory and contains no software registration or CPU state.

use hw_model_io::memory::MemoryAccessError;
use hw_model_io::memory::SharedMemoryAccess;
use hw_model_pipeline::{AsyncExecutor, AsyncRunError};
use pdma_model_dma::{Dma, Hardware};
use pdma_model_host::runtime::Model;

use crate::TestResult;

pub(super) fn assemble(
    memory: SharedMemoryAccess<(), MemoryAccessError>,
) -> TestResult<(Model<SharedMemoryAccess<(), MemoryAccessError>>, Hardware)> {
    let device = Dma::new(memory, 3)?;
    let hardware = device.hardware();
    Ok((Model::new(device), hardware))
}

pub(super) async fn drive(
    model: Model<SharedMemoryAccess<(), MemoryAccessError>>,
    hardware: Hardware,
) -> TestResult {
    let executor = AsyncExecutor::new(model);
    let mut dma = hw_model_pipeline::device(hardware);
    match executor.drive(&mut dma).await {
        Ok(()) => Err("sustained hardware worker unexpectedly completed".into()),
        Err(AsyncRunError::Stage(error)) => Err(error.into()),
        Err(AsyncRunError::Run(error)) => Err(error.into()),
        Err(AsyncRunError::BackendInteraction(error)) => match error {},
    }
}
