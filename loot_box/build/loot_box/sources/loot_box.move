/// Loot Box System with On-Chain Randomness
/// Domain: Gaming / NFTs  |  Language: Sui Move
///
/// Players purchase loot boxes using SUI tokens and receive a randomly
/// generated GameItem NFT with varying rarity tiers. Randomness is
/// cryptographically secure and tamper-proof via sui::random.
///
/// Rarity Distribution:
///   Common    60%  (roll  0-59)   Power  1-10
///   Rare      25%  (roll 60-84)   Power 11-25
///   Epic      12%  (roll 85-96)   Power 26-40
///   Legendary  3%  (roll 97-99)   Power 41-50

module loot_box::loot_box {

    // ===== Imports =====
    use sui::random::{Self, Random};
    use sui::coin::{Self, Coin};
    use sui::sui::SUI;
    use sui::balance::{Self, Balance};
    use sui::event;
    use sui::dynamic_field;

    // ===== Error Codes =====
    const EInsufficientPayment: u64 = 0;
    const EInvalidWeights:      u64 = 1;

    // ===== Rarity Constants =====
    const RARITY_COMMON:    u8 = 0;
    const RARITY_RARE:      u8 = 1;
    const RARITY_EPIC:      u8 = 2;
    const RARITY_LEGENDARY: u8 = 3;

    /// Guarantee a Legendary after this many boxes without one (pity system)
    const PITY_THRESHOLD: u64 = 30;

    // ===== Object Definitions =====

    /// Shared object — stores game settings; accessible by all players.
    public struct GameConfig has key {
        id: UID,
        /// [Common, Rare, Epic, Legendary] weights. Must sum to 100.
        rarity_weights: vector<u8>,
        /// Price per loot box in MIST (1 SUI = 1_000_000_000 MIST)
        loot_box_price: u64,
        /// Treasury holding all purchase revenue
        treasury: Balance<SUI>,
        /// Lifetime counter of loot boxes sold
        total_boxes_sold: u64,
    }

    /// Owned capability — admin-only gating via Move's capability pattern.
    public struct AdminCap has key, store {
        id: UID,
    }

    /// Owned object — an unopened loot box. Rarity resolved only on open.
    public struct LootBox has key, store {
        id: UID,
        owner: address,
    }

    /// Owned NFT — the reward item. Has `key` (on-chain object) + `store`
    /// (can be transferred / listed on marketplaces).
    public struct GameItem has key, store {
        id: UID,
        name: vector<u8>,
        rarity_tier: u8,   // 0=Common  1=Rare  2=Epic  3=Legendary
        power_level: u8,   // determined by rarity range
        minted_for: address,
    }

    /// Event — emitted every time a loot box is opened.
    public struct LootBoxOpened has copy, drop {
        item_id:     ID,
        rarity_tier: u8,
        power_level: u8,
        owner:       address,
    }

    // ===== Module Initializer =====

    /// Called exactly once on publish.
    /// Creates a shared GameConfig and transfers AdminCap to the publisher.
    fun init(ctx: &mut TxContext) {
        let config = GameConfig {
            id: object::new(ctx),
            rarity_weights: vector[60u8, 25u8, 12u8, 3u8],
            loot_box_price: 100_000_000,          // 0.1 SUI
            treasury: balance::zero<SUI>(),
            total_boxes_sold: 0,
        };
        transfer::share_object(config);

        let cap = AdminCap { id: object::new(ctx) };
        transfer::transfer(cap, tx_context::sender(ctx));
    }

    // ===== Function #2 — Purchase Loot Box =====

    /// Player pays SUI and receives an owned LootBox object.
    /// Rarity is NOT determined here — only when the box is opened.
    public fun purchase_loot_box(
        config: &mut GameConfig,
        payment: Coin<SUI>,
        ctx: &mut TxContext,
    ) {
        assert!(coin::value(&payment) >= config.loot_box_price, EInsufficientPayment);

        balance::join(&mut config.treasury, coin::into_balance(payment));
        config.total_boxes_sold = config.total_boxes_sold + 1;

        let buyer = tx_context::sender(ctx);
        transfer::transfer(LootBox { id: object::new(ctx), owner: buyer }, buyer);
    }

    // ===== Function #3 — Open Loot Box (CRITICAL) =====

    /// Opens a loot box using on-chain randomness.
    /// Mints a GameItem NFT, burns the LootBox, and emits an event.
    ///
    /// WHY `entry` (NOT `public entry`):
    ///   Making this non-composable prevents an attacker from wrapping the
    ///   call inside a programmable transaction that aborts unless the roll
    ///   is Legendary — effectively letting them retry for free.
    ///
    /// RANDOMNESS RULE:
    ///   RandomGenerator is created HERE and never passed as an argument.
    ///   The Random shared object (0x8) is passed by reference only.
    entry fun open_loot_box(
        config: &mut GameConfig,
        loot_box: LootBox,
        r: &Random,
        ctx: &mut TxContext,
    ) {
        let opener = tx_context::sender(ctx);

        // --- Pity System (Bonus Challenge) ---
        // Each player's "boxes opened without Legendary" is stored as a
        // dynamic field keyed by their address on the GameConfig object.
        let pity_count: u64 = if (dynamic_field::exists_(&config.id, opener)) {
            *dynamic_field::borrow<address, u64>(&config.id, opener)
        } else {
            0
        };
        let force_legendary = pity_count >= PITY_THRESHOLD;

        // --- On-Chain Randomness ---
        // RandomGenerator must be created INSIDE the consuming function.
        let mut gen = random::new_generator(r, ctx);
        let roll    = random::generate_u8_in_range(&mut gen, 0, 99);

        let rarity_tier = if (force_legendary) {
            RARITY_LEGENDARY
        } else {
            determine_rarity(&config.rarity_weights, roll)
        };

        // --- Update Pity Counter ---
        let new_pity = if (rarity_tier == RARITY_LEGENDARY) { 0u64 } else { pity_count + 1 };
        if (dynamic_field::exists_(&config.id, opener)) {
            *dynamic_field::borrow_mut<address, u64>(&mut config.id, opener) = new_pity;
        } else {
            dynamic_field::add(&mut config.id, opener, new_pity);
        };

        // --- Generate Power Level ---
        let power_level = generate_power_level(&mut gen, rarity_tier);

        // --- Mint GameItem NFT ---
        let item_uid  = object::new(ctx);
        let item_id   = object::uid_to_inner(&item_uid);
        let game_item = GameItem {
            id: item_uid,
            name: build_item_name(rarity_tier),
            rarity_tier,
            power_level,
            minted_for: opener,
        };

        // --- Emit Event ---
        event::emit(LootBoxOpened { item_id, rarity_tier, power_level, owner: opener });

        // --- Burn LootBox (consume / delete the object) ---
        let LootBox { id: box_id, owner: _ } = loot_box;
        object::delete(box_id);

        // --- Transfer NFT to opener ---
        transfer::public_transfer(game_item, opener);
    }

    // ===== Function #4 — View Item Stats =====

    /// Returns (name, rarity_tier, power_level). Pure view, no state change.
    public fun get_item_stats(item: &GameItem): (vector<u8>, u8, u8) {
        (item.name, item.rarity_tier, item.power_level)
    }

    // ===== Function #5 — Transfer Item =====

    /// Owner sends their GameItem to another address.
    /// Uses public_transfer since GameItem has `store` ability — this is
    /// the correct pattern for types intended to be freely transferable.
    public fun transfer_item(
        item: GameItem,
        recipient: address,
        _ctx: &mut TxContext,
    ) {
        transfer::public_transfer(item, recipient);
    }

    // ===== Function #6 — Burn Item =====

    /// Owner permanently destroys an item.
    public fun burn_item(item: GameItem, _ctx: &mut TxContext) {
        let GameItem { id, name: _, rarity_tier: _, power_level: _, minted_for: _ } = item;
        object::delete(id);
    }

    // ===== Function #7 — Update Rarity Weights (Admin) =====

    /// Admin adjusts drop rates. Requires AdminCap.
    /// `new_weights` must have 4 elements summing to 100.
    public fun update_rarity_weights(
        _cap: &AdminCap,
        config: &mut GameConfig,
        new_weights: vector<u8>,
        _ctx: &mut TxContext,
    ) {
        assert!(vector::length(&new_weights) == 4, EInvalidWeights);
        let sum = (*vector::borrow(&new_weights, 0) as u64)
                + (*vector::borrow(&new_weights, 1) as u64)
                + (*vector::borrow(&new_weights, 2) as u64)
                + (*vector::borrow(&new_weights, 3) as u64);
        assert!(sum == 100, EInvalidWeights);
        config.rarity_weights = new_weights;
    }

    // ===== Admin: Withdraw Treasury =====

    /// Admin withdraws SUI revenue from the treasury.
    public fun withdraw_treasury(
        _cap: &AdminCap,
        config: &mut GameConfig,
        amount: u64,
        recipient: address,
        ctx: &mut TxContext,
    ) {
        let coin = coin::from_balance(balance::split(&mut config.treasury, amount), ctx);
        transfer::public_transfer(coin, recipient);
    }

    // ===== View Helpers =====

    public fun get_price(config: &GameConfig): u64            { config.loot_box_price }
    public fun get_rarity_weights(config: &GameConfig): vector<u8> { config.rarity_weights }
    public fun get_total_boxes_sold(config: &GameConfig): u64 { config.total_boxes_sold }

    // ===== Internal Helpers =====

    /// Maps roll (0–99) to a rarity tier using cumulative weight boundaries.
    fun determine_rarity(weights: &vector<u8>, roll: u8): u8 {
        let common_max = *vector::borrow(weights, 0);                  // 60
        let rare_max   = common_max + *vector::borrow(weights, 1);     // 85
        let epic_max   = rare_max   + *vector::borrow(weights, 2);     // 97

        if      (roll < common_max) { RARITY_COMMON }
        else if (roll < rare_max)   { RARITY_RARE }
        else if (roll < epic_max)   { RARITY_EPIC }
        else                        { RARITY_LEGENDARY }
    }

    /// Generates power level within the tier's defined range.
    fun generate_power_level(gen: &mut random::RandomGenerator, rarity: u8): u8 {
        if      (rarity == RARITY_COMMON)    { random::generate_u8_in_range(gen,  1, 10) }
        else if (rarity == RARITY_RARE)      { random::generate_u8_in_range(gen, 11, 25) }
        else if (rarity == RARITY_EPIC)      { random::generate_u8_in_range(gen, 26, 40) }
        else                                 { random::generate_u8_in_range(gen, 41, 50) }
    }

    /// Returns an item name string based on rarity.
    fun build_item_name(rarity: u8): vector<u8> {
        if      (rarity == RARITY_COMMON)    { b"Common Iron Sword" }
        else if (rarity == RARITY_RARE)      { b"Rare Silver Shield" }
        else if (rarity == RARITY_EPIC)      { b"Epic Void Staff" }
        else                                 { b"Legendary Dragon Blade" }
    }

    // ===== Test-Only Exports =====
    #[test_only]
    public fun init_for_testing(ctx: &mut TxContext) { init(ctx) }

    #[test_only]
    public fun get_rarity_tier(item: &GameItem): u8 { item.rarity_tier }

    #[test_only]
    public fun get_power_level_test(item: &GameItem): u8 { item.power_level }

    #[test_only]
    public fun get_pity_count(config: &GameConfig, player: address): u64 {
        if (dynamic_field::exists_(&config.id, player)) {
            *dynamic_field::borrow<address, u64>(&config.id, player)
        } else { 0 }
    }

    #[test_only]
    public fun determine_rarity_for_test(weights: &vector<u8>, roll: u8): u8 {
        determine_rarity(weights, roll)
    }
}
