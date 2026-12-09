use std::future::{Future, ready};
use std::sync::{
    Mutex,
    atomic::{AtomicUsize, Ordering},
};

use hw_model_pipeline::{AsyncInteractionBackend, StepResult};

use super::stages::Environment;

#[derive(Debug, Default)]
pub struct Backend {
    environment: Mutex<Environment>,
    blocked_interactions: AtomicUsize,
}

impl Backend {
    pub fn open(&self) -> Result<(), &'static str> {
        self.environment
            .lock()
            .map_err(|_| "poisoned environment")?
            .writable = true;
        Ok(())
    }

    pub(super) fn snapshot(&self) -> Result<Environment, &'static str> {
        Ok(self
            .environment
            .lock()
            .map_err(|_| "poisoned environment")?
            .clone())
    }

    pub fn blocked_interactions(&self) -> usize {
        self.blocked_interactions.load(Ordering::Relaxed)
    }
}

impl AsyncInteractionBackend<Environment> for Backend {
    type Error = &'static str;

    async fn yield_now(&self) {
        tokio::task::yield_now().await;
    }

    fn interact<O, E, F>(
        &self,
        interaction: F,
    ) -> impl Future<Output = Result<StepResult<O, E>, Self::Error>> + Send
    where
        O: Send,
        E: Send,
        F: FnOnce(&mut Environment) -> StepResult<O, E> + Send,
    {
        ready(
            self.environment
                .lock()
                .map(|mut environment| {
                    if !environment.writable {
                        self.blocked_interactions.fetch_add(1, Ordering::Relaxed);
                    }
                    interaction(&mut environment)
                })
                .map_err(|_| "poisoned environment"),
        )
    }
}
