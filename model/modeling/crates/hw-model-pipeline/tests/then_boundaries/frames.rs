use hw_model_pipeline::{Operation, PipelineExt, StepExecutor, StepOutcome, Then};

use super::fixtures::{Call, Context, Effect, Prepare};

#[test]
fn preparation_hands_off_without_executing_effect() {
    // Given: request preparation before an effect.
    let mut pipeline = Prepare::default().then(Effect::default());
    let mut operation = Operation::new(10);
    let mut context = Context::default();

    // When: the executor advances one step.
    let outcome = StepExecutor.step(&mut pipeline, &mut operation, &mut context);

    // Then: only preparation runs.
    assert_eq!(outcome, Ok(StepOutcome::InProgress));
    assert_eq!(context.calls, [Call::Prepare(10)]);
}

#[test]
fn effect_hands_off_without_executing_preparation() {
    // Given: an effect before result preparation.
    let mut pipeline = Effect::default().then(Prepare::default());
    let mut operation = Operation::new(10);
    let mut context = Context::default();

    // When: the executor advances one step.
    let outcome = StepExecutor.step(&mut pipeline, &mut operation, &mut context);

    // Then: the effect is committed and result preparation waits.
    assert_eq!(outcome, Ok(StepOutcome::InProgress));
    assert_eq!(context.calls, [Call::Effect(10)]);
}

#[test]
fn left_nested_chain_runs_one_leaf_per_step() {
    // Given: preparation and reduction around two effects.
    let mut pipeline = Prepare::default()
        .then(Effect::default())
        .then(Prepare::default())
        .then(Effect::default());
    let mut operation = Operation::new(10);
    let mut context = Context::default();

    // When: the executor drives the four leaves.
    let mut snapshots = Vec::new();
    let outcomes: Vec<_> = (0..4)
        .map(|_| {
            let outcome = StepExecutor.step(&mut pipeline, &mut operation, &mut context);
            snapshots.push(std::mem::take(&mut context.calls));
            outcome
        })
        .collect();

    // Then: handoffs preserve values and expose every leaf boundary.
    assert_eq!(
        outcomes,
        [
            Ok(StepOutcome::InProgress),
            Ok(StepOutcome::InProgress),
            Ok(StepOutcome::InProgress),
            Ok(StepOutcome::Complete(Ok(14))),
        ]
    );
    assert_eq!(
        snapshots,
        [
            vec![Call::Prepare(10)],
            vec![Call::Effect(11)],
            vec![Call::Prepare(12)],
            vec![Call::Effect(13)]
        ]
    );
}

#[test]
fn right_nested_chain_runs_one_leaf_per_step() {
    // Given: preparation before a right-nested effect/preparation/effect chain.
    let child = Effect::default().then(Prepare::default().then(Effect::default()));
    let mut pipeline = Prepare::default().then(child);
    let mut operation = Operation::new(10);
    let mut context = Context::default();

    // When: the executor drives the four leaves.
    let mut snapshots = Vec::new();
    let outcomes: Vec<_> = (0..4)
        .map(|_| {
            let outcome = StepExecutor.step(&mut pipeline, &mut operation, &mut context);
            snapshots.push(std::mem::take(&mut context.calls));
            outcome
        })
        .collect();

    // Then: nesting preserves the same payload and effect boundaries.
    assert_eq!(
        outcomes,
        [
            Ok(StepOutcome::InProgress),
            Ok(StepOutcome::InProgress),
            Ok(StepOutcome::InProgress),
            Ok(StepOutcome::Complete(Ok(14))),
        ]
    );
    assert_eq!(
        snapshots,
        [
            vec![Call::Prepare(10)],
            vec![Call::Effect(11)],
            vec![Call::Prepare(12)],
            vec![Call::Effect(13)]
        ]
    );
}

#[test]
fn nested_preparation_preserves_every_handoff() {
    // Given: two preparation stages before an effect.
    let mut pipeline = Prepare::default()
        .then(Prepare::default())
        .then(Effect::default());
    let mut operation = Operation::new(10);
    let mut context = Context::default();

    // When: both preparation steps finish.
    let outcomes: Vec<_> = (0..2)
        .map(|_| StepExecutor.step(&mut pipeline, &mut operation, &mut context))
        .collect();

    // Then: preparation completes without starting the effect.
    assert_eq!(
        outcomes,
        [Ok(StepOutcome::InProgress), Ok(StepOutcome::InProgress)]
    );
    assert_eq!(context.calls, [Call::Prepare(10), Call::Prepare(11)]);
}

#[test]
fn borrowed_stage_preserves_handoff_boundary() {
    // Given: a borrowed preparation stage before an effect.
    let mut prepare = Prepare::default();
    let mut pipeline = Then::new(&mut prepare, Effect::default());
    let mut operation = Operation::new(10);
    let mut context = Context::default();

    // When: the executor advances through the borrowed stage.
    let outcome = StepExecutor.step(&mut pipeline, &mut operation, &mut context);

    // Then: borrowing preserves the boundary before the effect.
    assert_eq!(outcome, Ok(StepOutcome::InProgress));
    assert_eq!(context.calls, [Call::Prepare(10)]);
}

#[test]
fn two_effect_stages_keep_their_boundary() {
    // Given: two effect stages.
    let mut pipeline = Effect::default().then(Effect::default());
    let mut operation = Operation::new(10);
    let mut context = Context::default();

    // When: the executor advances one step.
    let outcome = StepExecutor.step(&mut pipeline, &mut operation, &mut context);

    // Then: only upstream interacts.
    assert_eq!(outcome, Ok(StepOutcome::InProgress));
    assert_eq!(context.calls, [Call::Effect(10)]);
}
