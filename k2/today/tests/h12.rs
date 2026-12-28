//! H-12 on Stellar's main network as it is in December 2026.
//!
//! Since protocol 28, from September 2026, a call gives its memory back when it ends. That doesn't
//! run out anymore. What runs out next is the number of ledger entries a transaction may touch.

use today::*;

const LEDGER_ENTRIES: u32 = 400;
const MEMORY: i64 = 40 * 1024 * 1024;
const INSTRUCTIONS: i64 = 400_000_000;

/// The most that K2 allows is no problem anymore. Here it's 14 deposits and a loan.
#[test]
fn fifteen_real_assets_fit() {
    let market = Market::new(15);
    for asset in &market.assets[2..] {
        market.supply(&market.borrower, asset, TOKEN);
    }
    market.set_first_price(DOLLAR * 80 / 100);
    for used in [market.in_one_step(false), market.in_two_steps()] {
        assert!(used.ledger_entries < LEDGER_ENTRIES / 2);
        assert!(used.memory < MEMORY / 2);
        assert!(used.instructions < INSTRUCTIONS / 2);
    }
}

#[test]
fn forty_six_empty_flags_dont() {
    let market = Market::new(48);
    market.add_empty_flags(43);
    market.set_first_price(DOLLAR * 80 / 100);
    assert!(market.in_one_step(false).ledger_entries <= LEDGER_ENTRIES);
    assert!(market.in_two_steps().ledger_entries <= LEDGER_ENTRIES);

    // On a node the same calls touch up to two entries less. With 45 flags, one of them would
    // still fit there, with exactly 400.
    market.add_empty_flags(46);
    assert!(market.in_one_step(false).ledger_entries > LEDGER_ENTRIES);
    assert!(market.in_one_step(true).ledger_entries > LEDGER_ENTRIES);
    assert!(market.in_two_steps().ledger_entries > LEDGER_ENTRIES);
}

#[test]
fn sixty_two_with_cached_prices() {
    let market = Market::new(64);
    market.add_empty_flags(59);
    market.set_first_price(DOLLAR * 80 / 100);
    market.cache_all_prices();
    assert!(market.in_one_step(false).ledger_entries <= LEDGER_ENTRIES);
    assert!(market.in_two_steps().ledger_entries <= LEDGER_ENTRIES);

    market.add_empty_flags(62);
    assert!(market.in_one_step(false).ledger_entries > LEDGER_ENTRIES);
    assert!(market.in_one_step(true).ledger_entries > LEDGER_ENTRIES);
    assert!(market.in_two_steps().ledger_entries > LEDGER_ENTRIES);
}
