//! The market with the version of Soroban that Stellar's main network runs in December 2026.

#![allow(clippy::too_many_arguments)] // some of K2's functions have eight

#[path = "../../market.rs"]
mod market;
pub use market::*;

fn switch_limits_off(env: &soroban_sdk::Env) {
    env.cost_estimate().disable_resource_limits();
}
