#![allow(missing_docs, reason = "external behavior acceptance tests")]

pub mod backend;
pub mod stages;

use std::{future::Future, task::Context};

use backend::Backend;
use hw_model_pipeline::{AsyncExecutor, Operation, PipelineExt, RunError, StepOutcome};
use stages::*;

#[test]
fn nested_hardware_reuses_objects_and_propagates_domain_results() {
    // Given existing hardware and non-Clone requests with correlation identity.
    let mut hardware = Decode.then(Compute { factor: 2 }.then(Publish));
    let mut environment = Environment {
        writable: true,
        ..Environment::default()
    };
    for (request, expected) in [
        (
            Request {
                id: 41,
                bytes: vec![3, 7],
            },
            Response {
                id: 41,
                result: Ok(20),
            },
        ),
        (
            Request {
                id: 42,
                bytes: vec![200],
            },
            Response {
                id: 42,
                result: Err(Overflow),
            },
        ),
    ] {
        // When a fresh operation traverses the same nested hardware topology.
        let mut operation = Operation::new(request);
        assert_eq!(
            operation.step(&mut hardware, &mut environment),
            Ok(StepOutcome::InProgress)
        );
        assert_eq!(
            operation.step(&mut hardware, &mut environment),
            Ok(StepOutcome::InProgress)
        );
        // Then faults are data delivered to publication, and completion is inert.
        assert_eq!(
            operation.step(&mut hardware, &mut environment),
            Ok(StepOutcome::Complete(Ok(expected)))
        );
        assert_eq!(
            operation.step(&mut hardware, &mut environment),
            Err(RunError::Exhausted)
        );
    }
    assert_eq!(environment.accepted, [41, 42]);
    assert_eq!(environment.executed, [41, 42]);
    assert_eq!(environment.responses, [41, 42]);
}

#[tokio::test]
async fn dropping_native_driver_future_preserves_pending_transfer() {
    // Given a full response sink after execution has consumed an owned request.
    let backend = Backend::default();
    let executor = AsyncExecutor::new(&backend);
    let mut hardware = Decode.then(Compute { factor: 3 }.then(Publish));
    let mut operation = Operation::new(Request {
        id: 9,
        bytes: vec![2, 5],
    });
    let mut future = Box::pin(executor.run(&mut hardware, &mut operation));
    for _ in 0..3 {
        assert!(
            future
                .as_mut()
                .poll(&mut Context::from_waker(std::task::Waker::noop()))
                .is_pending()
        );
    }
    // When only the standard driving future is canceled, then resumed after readiness.
    drop(future);
    let stalled = backend.snapshot().unwrap();
    assert_eq!(stalled.accepted, [9]);
    assert_eq!(stalled.executed, [9]);
    assert_eq!(stalled.responses, []);
    backend.open().unwrap();
    let response = executor.run(&mut hardware, &mut operation).await.unwrap();
    // Then the retained value arrives once without re-execution or lost identity.
    assert_eq!(
        response,
        Response {
            id: 9,
            result: Ok(21)
        }
    );
    let environment = backend.snapshot().unwrap();
    assert_eq!(environment.accepted, [9]);
    assert_eq!(environment.executed, [9]);
    assert_eq!(environment.responses, [9]);
}

#[tokio::test]
async fn cooperative_driver_observes_software_opening_backpressured_composition() {
    // Given a composed operation awaiting response capacity.
    let backend = Backend::default();
    let executor = AsyncExecutor::new(&backend);
    let mut hardware = Decode.then(Compute { factor: 4 }.then(Publish));
    let mut operation = Operation::new(Request {
        id: 88,
        bytes: vec![1, 2],
    });
    // When another async actor opens the sink during a cooperative yield.
    let (response, ()) = tokio::join!(biased; executor.run(&mut hardware, &mut operation), async {
        backend.open().unwrap();
    });
    // Then ordinary async execution propagates the typed transformed response.
    assert_eq!(
        response.unwrap(),
        Response {
            id: 88,
            result: Ok(12)
        }
    );
    assert_eq!(backend.snapshot().unwrap().responses, [88]);
    assert!(backend.blocked_interactions() > 0);
}
