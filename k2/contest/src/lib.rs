//! The market with the version of Soroban that K2 uses.

#![allow(clippy::too_many_arguments)] // some of K2's functions have eight

#[path = "../../market.rs"]
mod market;
pub use market::*;

fn switch_limits_off(env: &soroban_sdk::Env) {
    env.cost_estimate().budget().reset_unlimited();
}
