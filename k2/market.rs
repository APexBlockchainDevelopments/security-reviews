//! A small lending market made of K2's compiled contracts.
//!
//! `build-contracts.sh` builds them from the code that Code4rena reviewed. Nothing in this file is
//! K2's own: the tests call the contracts the way a borrower or a liquidator would.
//!
//! The limits of the network are switched off here. The tests compare what a call used with them.

use soroban_sdk::{
    contract, contractimpl, symbol_short,
    testutils::{Address as _, EnvTestConfig, Ledger as _},
    token::{StellarAssetClient, TokenClient},
    vec, Address, Env, String,
};

pub mod router {
    soroban_sdk::contractimport!(file = "../contracts/k2_kinetic_router.wasm");
}
pub mod fixed_router {
    soroban_sdk::contractimport!(file = "../contracts/k2_kinetic_router_fixed.wasm");
}
pub mod oracle {
    soroban_sdk::contractimport!(file = "../contracts/k2_price_oracle.wasm");
}
pub mod a_token {
    soroban_sdk::contractimport!(file = "../contracts/k2_a_token.wasm");
}
pub mod debt_token {
    soroban_sdk::contractimport!(file = "../contracts/k2_debt_token.wasm");
}
pub mod interest {
    soroban_sdk::contractimport!(file = "../contracts/k2_interest_rate_strategy.wasm");
}
pub mod reflector {
    soroban_sdk::contractimport!(file = "../contracts/reflector_oracle.wasm");
}

/// One whole token. Most tokens on Stellar have 7 decimals.
pub const TOKEN: u128 = 10_000_000;
/// One dollar, as the price feed counts it.
pub const DOLLAR: i128 = 100_000_000_000_000;

/// Sells any token for 80 cents. A real exchange costs more to call than this one.
#[contract]
struct Exchange;

#[contractimpl]
impl Exchange {
    pub fn execute_swap(
        env: Env,
        _from: Address,
        to: Address,
        amount: u128,
        _least: u128,
        recipient: Address,
    ) -> u128 {
        let out = amount * 8 / 10;
        TokenClient::new(&env, &to).transfer(
            &env.current_contract_address(),
            &recipient,
            &(out as i128),
        );
        out
    }
}

/// Every asset costs one dollar, and there are a million of each to borrow. The borrower has put in
/// 10,000 of the first one and borrowed 7,000 of the second.
pub struct Market {
    pub env: Env,
    pub assets: std::vec::Vec<Address>,
    pub borrower: Address,
    pub liquidator: Address,
    pub admin: Address,
    router: Address,
    oracle: Address,
    feed: Address,
    exchange: Address,
    turn: u8,
}

/// What a call used.
pub struct Used {
    pub instructions: i64,
    pub memory: i64,
    pub ledger_entries: u32,
}

fn configure(env: &mut Env) {
    env.set_config(EnvTestConfig {
        capture_snapshot_at_drop: false,
    });
    env.mock_all_auths();
    crate::switch_limits_off(env);
}

impl Market {
    pub fn new(assets: usize) -> Self {
        let mut env = Env::default();
        configure(&mut env);
        env.ledger().set_timestamp(1_776_384_000); // April 17, 2026, when the contest began

        let admin = Address::generate(&env);
        let nobody = Address::generate(&env); // for the roles that the tests don't use
        let market = Market {
            assets: (0..assets)
                .map(|_| {
                    env.register_stellar_asset_contract_v2(admin.clone())
                        .address()
                })
                .collect(),
            borrower: Address::generate(&env),
            liquidator: Address::generate(&env),
            router: env.register(router::WASM, ()),
            oracle: env.register(oracle::WASM, ()),
            feed: env.register(reflector::WASM, ()),
            exchange: env.register(Exchange, ()),
            turn: 0,
            admin,
            env,
        };
        let (env, admin) = (&market.env, &market.admin);

        let mut priced = vec![env];
        for asset in &market.assets {
            priced.push_back(reflector::Asset::Stellar(asset.clone()));
        }
        reflector::Client::new(env, &market.feed).config(&reflector::ConfigData {
            admin: admin.clone(),
            assets: priced,
            base_asset: reflector::Asset::Other(symbol_short!("USD")),
            decimals: 14,
            resolution: 300_000,
            period: 86_400_000,
        });
        market.set_first_price(DOLLAR);

        market
            .oracle()
            .initialize(admin, &market.feed, &nobody, &nobody);
        let router = market.router();
        router.initialize(admin, admin, &market.oracle, &nobody, &nobody, &None);
        router.set_pool_configurator(admin);
        router.set_swap_handler_whitelist(&vec![env, market.exchange.clone()]);

        let interest = env.register(interest::WASM, ());
        interest::Client::new(env, &interest).initialize(
            admin,
            &0,
            &40_000_000_000_000_000_000_000_000,
            &1_000_000_000_000_000_000_000_000_000,
            &800_000_000_000_000_000_000_000_000,
        );
        for asset in &market.assets {
            market.list(asset, &interest);
            market.supply(&Address::generate(env), asset, 1_000_000 * TOKEN);
        }

        let (borrower, first, second) = (&market.borrower, &market.assets[0], &market.assets[1]);
        market.supply(borrower, first, 10_000 * TOKEN);
        router.borrow(borrower, second, &(7_000 * TOKEN), &1, &0, borrower);
        market.fund(&market.liquidator, second, 10_000 * TOKEN);
        market.fund(&market.exchange, second, 100_000 * TOKEN);
        market
    }

    fn list(&self, asset: &Address, interest: &Address) {
        let (env, admin) = (&self.env, &self.admin);
        let a_token = env.register(a_token::WASM, ());
        a_token::Client::new(env, &a_token).initialize(
            admin,
            asset,
            &self.router,
            &String::from_str(env, "Deposit"),
            &String::from_str(env, "DEP"),
            &7,
        );
        let debt_token = env.register(debt_token::WASM, ());
        debt_token::Client::new(env, &debt_token).initialize(
            admin,
            asset,
            &self.router,
            &String::from_str(env, "Debt"),
            &String::from_str(env, "DEBT"),
            &7,
        );
        self.router().init_reserve(
            admin,
            asset,
            &a_token,
            &debt_token,
            interest,
            admin,
            &router::InitReserveParams {
                decimals: 7,
                ltv: 8_000,
                liquidation_threshold: 8_500,
                liquidation_bonus: 500,
                reserve_factor: 1_000,
                supply_cap: 0,
                borrow_cap: 0,
                borrowing_enabled: true,
                flashloan_enabled: true,
            },
        );
        self.oracle()
            .add_asset(admin, &oracle::Asset::Stellar(asset.clone()));
    }

    /// Gives someone tokens, and lets the router take them.
    pub fn fund(&self, who: &Address, asset: &Address, amount: u128) {
        StellarAssetClient::new(&self.env, asset).mint(who, &(amount as i128));
        let until = self.env.ledger().sequence() + 1_000;
        TokenClient::new(&self.env, asset).approve(who, &self.router, &(amount as i128), &until);
    }

    pub fn supply(&self, who: &Address, asset: &Address, amount: u128) {
        self.fund(who, asset, amount);
        self.router().supply(who, asset, &amount, who, &0);
    }

    pub fn flag(&self, who: &Address, asset: &Address, as_collateral: bool) {
        self.router()
            .set_user_use_reserve_as_coll(who, asset, &as_collateral);
    }

    /// Like `flag`, but returns the number of the error if K2 refuses.
    pub fn try_flag(&self, who: &Address, asset: &Address) -> Result<(), u32> {
        let router = self.router();
        let result = router.try_set_user_use_reserve_as_coll(who, asset, &true);
        result.map(|_| ()).map_err(|error| error.unwrap() as u32)
    }

    /// The borrower marks assets as collateral that they don't hold.
    pub fn add_empty_flags(&self, count: usize) {
        for asset in &self.assets[2..2 + count] {
            self.flag(&self.borrower, asset, true);
        }
    }

    /// How many assets the health check has to go through for someone.
    pub fn active_assets(&self, who: &Address) -> u32 {
        let flags = self.router().get_user_configuration(who).data;
        (0..64)
            .filter(|asset| flags >> (2 * asset) & 0b11 != 0)
            .count() as u32
    }

    pub fn debt(&self) -> u128 {
        let loan = self.router().get_user_account_data(&self.borrower);
        loan.total_debt_base
    }

    /// The price feed publishes new prices, five minutes after the last ones.
    pub fn set_first_price(&self, price: i128) {
        let now = self.env.ledger().timestamp() + 300;
        self.env.ledger().set_timestamp(now);
        let mut prices = vec![&self.env, price];
        for _ in 1..self.assets.len() {
            prices.push_back(DOLLAR);
        }
        reflector::Client::new(&self.env, &self.feed).set_price(&prices, &(now * 1_000));
    }

    /// Asks K2 for a price. Anyone can, and K2 then compares the next one with it.
    pub fn read_price(&self, asset: &Address) {
        self.oracle()
            .get_asset_price(&oracle::Asset::Stellar(asset.clone()));
    }

    /// Stores every price in K2's cache, which is off unless the admin turns it on.
    pub fn cache_all_prices(&self) {
        self.oracle().set_price_cache_ttl(&self.admin, &60);
        for asset in &self.assets {
            self.read_price(asset);
        }
    }

    /// The liquidator repays 1,000 of the debt. For that they get some of the collateral, or the
    /// borrower's deposit of it.
    pub fn liquidate(&self, get_deposit: bool) {
        let (first, second) = (&self.assets[0], &self.assets[1]);
        self.router().liquidation_call(
            &self.liquidator,
            first,
            second,
            &self.borrower,
            &(1_000 * TOKEN),
            &get_deposit,
        );
    }

    /// K2's other way, in two transactions: the collateral itself pays for the debt.
    pub fn prepare(&self) {
        let (first, second) = (&self.assets[0], &self.assets[1]);
        self.router().prepare_liquidation(
            &self.liquidator,
            &self.borrower,
            second,
            first,
            &(1_000 * TOKEN),
            &1,
            &Some(self.exchange.clone()),
        );
    }

    pub fn execute(&self) {
        let (first, second) = (&self.assets[0], &self.assets[1]);
        let deadline = self.env.ledger().timestamp() + 100;
        self.router().execute_liquidation(
            &self.liquidator,
            &self.borrower,
            second,
            first,
            &deadline,
        );
    }

    /// The market as the next transaction finds it. Within one test, Soroban also charges a call
    /// for everything that the calls before it have loaded.
    pub fn next(&self) -> Self {
        let mut env = Env::from_ledger_snapshot(self.env.to_ledger_snapshot());
        configure(&mut env);
        let turn = self.turn + 1;
        env.host().set_base_prng_seed([turn; 32]).unwrap(); // or it signs with a number it has used
        let copy = |address: &Address| Address::from_str(&env, &address.to_string().to_string());
        let exchange = copy(&self.exchange);
        env.register_at(&exchange, Exchange, ());
        Market {
            assets: self.assets.iter().map(copy).collect(),
            borrower: copy(&self.borrower),
            liquidator: copy(&self.liquidator),
            admin: copy(&self.admin),
            router: copy(&self.router),
            oracle: copy(&self.oracle),
            feed: copy(&self.feed),
            exchange,
            turn,
            env: env.clone(),
        }
    }

    /// What the last call used. An entry that is written counts once, as it does on the network.
    pub fn used(&self) -> Used {
        let used = self.env.cost_estimate().resources();
        Used {
            instructions: used.instructions,
            memory: used.mem_bytes,
            ledger_entries: used.memory_read_entries + used.disk_read_entries,
        }
    }

    /// Liquidates on a copy of the market, and returns what that used.
    pub fn in_one_step(&self, get_deposit: bool) -> Used {
        let market = self.next();
        market.liquidate(get_deposit);
        market.used()
    }

    /// The same in two transactions. The second one always uses more.
    pub fn in_two_steps(&self) -> Used {
        let market = self.next();
        market.prepare();
        let market = market.next();
        market.execute();
        market.used()
    }

    pub fn router(&self) -> router::Client<'_> {
        router::Client::new(&self.env, &self.router)
    }

    pub fn oracle(&self) -> oracle::Client<'_> {
        oracle::Client::new(&self.env, &self.oracle)
    }

    /// Upgrades the router to the one with `fix.patch`.
    pub fn upgrade(&self) {
        let fixed = self.env.deployer().upload_contract_wasm(fixed_router::WASM);
        self.router().upgrade(&fixed);
    }

    pub fn fixed_router(&self) -> fixed_router::Client<'_> {
        fixed_router::Client::new(&self.env, &self.router)
    }
}
