//! H-12 with the version of Soroban that K2 uses.

use contest::*;
use soroban_sdk::{testutils::Address as _, vec, Address};

/// What one transaction may use on Stellar's main network, during the contest and today.
const MEMORY: i64 = 40 * 1024 * 1024;
const INSTRUCTIONS: i64 = 400_000_000;

/// A loan that has to be liquidated. The collateral lost a fifth of its price and is worth 8,000
/// dollars now. For the 7,000 of debt, K2 wants at least 8,235.
fn bad_loan(empty_flags: usize) -> Market {
    let market = Market::new(2 + empty_flags);
    market.add_empty_flags(empty_flags);
    market.set_first_price(DOLLAR * 80 / 100);
    market
}

// The bug

/// K2 allows 15 assets per user. This one has 16, and never deposited anything.
#[test]
fn anyone_can_flag_assets_they_dont_have() {
    let market = Market::new(16);
    let user = Address::generate(&market.env);
    for asset in &market.assets {
        market.flag(&user, asset, true);
        let signed = market.env.auths();
        assert_eq!((signed.len(), &signed[0].0), (1, &user)); // nobody else has to agree
    }
    assert_eq!(market.active_assets(&user), 16);
}

#[test]
fn a_bad_loan_can_be_liquidated() {
    let market = bad_loan(0);
    assert!(market.in_one_step(false).memory < MEMORY / 2);
    assert!(market.in_two_steps().memory < MEMORY / 2);

    let after = market.next();
    after.liquidate(false);
    assert!(after.debt() < market.debt());
}

#[test]
fn eight_empty_flags_still_fit() {
    let market = bad_loan(8);
    assert!(market.in_one_step(false).memory < MEMORY);
    assert!(market.in_two_steps().memory < MEMORY);
}

/// The limits are off in this test, and the calls go through. They only use too much memory.
#[test]
fn ten_block_every_way_to_liquidate() {
    let market = bad_loan(10);
    assert!(market.in_one_step(false).memory > MEMORY);
    assert!(market.in_one_step(true).memory > MEMORY);
    assert!(market.in_two_steps().memory > MEMORY);
    assert!(market.in_one_step(false).instructions < INSTRUCTIONS / 4);
}

/// The same with the limits on.
#[test]
#[should_panic(
    expected = r#"Error(Budget, ExceededLimit)], data:["contract call failed", liquidation_call,"#
)]
fn the_network_stops_the_call() {
    let market = bad_loan(10).next();
    let mut budget = market.env.cost_estimate().budget();
    budget.reset_limits(INSTRUCTIONS as u64, MEMORY as u64);
    market.liquidate(false);
}

#[test]
#[should_panic(
    expected = r#"Error(Budget, ExceededLimit)], data:["contract call failed", execute_liquidation,"#
)]
fn the_network_stops_the_two_step_call() {
    let market = bad_loan(10).next();
    market.prepare();
    let market = market.next();
    let mut budget = market.env.cost_estimate().budget();
    budget.reset_limits(INSTRUCTIONS as u64, MEMORY as u64);
    market.execute();
}

/// K2 can cache prices. That is off unless the admin turns it on, and only takes more flags.
#[test]
fn twenty_with_cached_prices() {
    let market = bad_loan(20);
    market.cache_all_prices();
    assert!(market.in_one_step(false).memory > MEMORY);
    assert!(market.in_one_step(true).memory > MEMORY);
    assert!(market.in_two_steps().memory > MEMORY);
}

/// The price goes on falling until the collateral doesn't cover the debt anymore.
#[test]
fn the_lenders_take_the_loss() {
    let market = Market::new(12);
    market.add_empty_flags(10);
    // K2 refuses a price that is more than 20% away from the last one it gave out.
    for percent in [80, 65, 53, 43] {
        market.set_first_price(DOLLAR * percent / 100);
        market.read_price(&market.assets[0]);
        assert!(market.in_one_step(false).memory > MEMORY);
        assert!(market.in_two_steps().memory > MEMORY);
    }
    let loan = market.router().get_user_account_data(&market.borrower);
    assert!(loan.total_collateral_base < loan.total_debt_base);
}

/// The flags don't lock the borrower in. They can pay everything back and take the collateral.
#[test]
fn the_borrower_can_still_leave() {
    let market = Market::new(12);
    market.add_empty_flags(10);
    market.fund(&market.borrower, &market.assets[1], 10_000 * TOKEN);

    let market = market.next();
    let (who, all) = (&market.borrower, &u128::MAX);
    market.router().repay(who, &market.assets[1], all, &1, who);
    assert!(market.used().memory < MEMORY);

    let market = market.next();
    let (who, first) = (&market.borrower, &market.assets[0]);
    market.router().withdraw(who, first, &(10_000 * TOKEN), who);
    assert!(market.used().memory < MEMORY);
}

/// 14 deposits and a loan, all of them real. K2 listed this as a known limit: a liquidation "works
/// up to ~6-7 reserves per user".
#[test]
fn fifteen_real_assets_dont_fit_either() {
    let market = Market::new(15);
    for asset in &market.assets[2..] {
        market.supply(&market.borrower, asset, TOKEN);
    }
    market.set_first_price(DOLLAR * 80 / 100);
    assert!(market.in_one_step(false).memory > MEMORY);
}

// With fix.patch

#[test]
fn the_fix_refuses_an_empty_flag() {
    let market = Market::new(4);
    let borrower = &market.borrower;
    assert_eq!(market.try_flag(borrower, &market.assets[2]), Ok(()));

    market.upgrade();
    let refused = Err(7); // InsufficientCollateral
    assert_eq!(market.try_flag(borrower, &market.assets[3]), refused);
}

/// Someone who switches flags off can hold more than 15 assets. They can't use all of them.
#[test]
fn the_fix_keeps_the_limit_of_fifteen() {
    let market = Market::new(16);
    market.upgrade();
    let user = &Address::generate(&market.env);
    let (first, last) = (&market.assets[0], &market.assets[15]);
    for asset in [first, last] {
        market.supply(user, asset, TOKEN);
        market.flag(user, asset, false);
    }
    for asset in &market.assets[1..15] {
        market.supply(user, asset, TOKEN);
    }
    market.router().borrow(user, last, &TOKEN, &1, &0, user);
    assert_eq!(market.active_assets(user), 15);

    let refused = Err(1); // MaxUserReservesExceeded
    assert_eq!(market.try_flag(user, first), refused);
    // The last one is among the 15 already, because the user borrowed it.
    assert_eq!(market.try_flag(user, last), Ok(()));
    assert_eq!(market.active_assets(user), 15);
}

#[test]
fn the_fix_leaves_real_deposits_alone() {
    let market = Market::new(2);
    market.upgrade();
    let user = Address::generate(&market.env);
    market.supply(&user, &market.assets[0], TOKEN);
    market.flag(&user, &market.assets[0], false);
    assert_eq!(market.active_assets(&user), 0);
    market.flag(&user, &market.assets[0], true);
    assert_eq!(market.active_assets(&user), 1);
}

/// Without this, a loan that was flagged before the fix would stay blocked.
#[test]
fn anyone_can_clear_old_empty_flags() {
    let market = bad_loan(10);
    market.upgrade();
    assert!(market.in_one_step(false).memory > MEMORY);

    let market = market.next();
    let mut assets = vec![&market.env];
    assets.extend(market.assets.iter().cloned());
    let router = market.fixed_router();
    router.clear_empty_collateral_flags(&market.borrower, &assets);
    assert!(market.used().memory < MEMORY);
    assert!(market.env.auths().is_empty());

    assert_eq!(market.active_assets(&market.borrower), 2); // the collateral and the debt
    assert!(market.in_one_step(false).memory < MEMORY / 2);
}
