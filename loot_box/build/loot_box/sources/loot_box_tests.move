/// Tests for the Loot Box System
/// Covers all 5 required test scenarios from the problem statement:
///   1. Game Initialization
///   2. Purchase
///   3. Open (with mock randomness)
///   4. Transfer
///   5. Burn

#[test_only]
module loot_box::loot_box_tests {

    use loot_box::loot_box::{Self, GameConfig, AdminCap, LootBox, GameItem};
    use sui::test_scenario as ts;
    use sui::coin;
    use sui::sui::SUI;
    use sui::random::{Self, Random};

    // Test addresses
    const ADMIN:   address = @0xAD;
    const PLAYER1: address = @0x1;
    const PLAYER2: address = @0x2;

    // --- WHY these helpers exist ---
    // random::create_for_testing() internally asserts ctx.sender() == @0x0
    // (the Sui system address). If called from any other sender it aborts.
    // We must begin a transaction AS @0x0 to call it safely.

    #[test_only]
    fun setup_with_random(scenario: &mut ts::Scenario) {
        // Step 1: deploy the game module (sender = ADMIN)
        loot_box::init_for_testing(ts::ctx(scenario));

        // Step 2: create the Random shared object FROM @0x0
        ts::next_tx(scenario, @0x0);
        random::create_for_testing(ts::ctx(scenario));
    }

    // ===== Test 1: Game Initialization =====

    #[test]
    fun test_init_game() {
        let mut scenario = ts::begin(ADMIN);
        {
            loot_box::init_for_testing(ts::ctx(&mut scenario));
        };

        // AdminCap goes to ADMIN
        ts::next_tx(&mut scenario, ADMIN);
        {
            assert!(ts::has_most_recent_for_sender<AdminCap>(&scenario), 0);
        };

        // GameConfig shared with correct defaults
        ts::next_tx(&mut scenario, PLAYER1);
        {
            let config  = ts::take_shared<GameConfig>(&scenario);
            let weights = loot_box::get_rarity_weights(&config);
            assert!(*vector::borrow(&weights, 0) == 60, 1);
            assert!(*vector::borrow(&weights, 1) == 25, 2);
            assert!(*vector::borrow(&weights, 2) == 12, 3);
            assert!(*vector::borrow(&weights, 3) ==  3, 4);
            assert!(loot_box::get_price(&config) == 100_000_000, 5);
            assert!(loot_box::get_total_boxes_sold(&config) == 0, 6);
            ts::return_shared(config);
        };

        ts::end(scenario);
    }

    // ===== Test 2: Purchase Loot Box =====

    #[test]
    fun test_purchase_loot_box() {
        let mut scenario = ts::begin(ADMIN);
        { loot_box::init_for_testing(ts::ctx(&mut scenario)); };

        ts::next_tx(&mut scenario, PLAYER1);
        {
            let mut config = ts::take_shared<GameConfig>(&scenario);
            let payment    = coin::mint_for_testing<SUI>(100_000_000, ts::ctx(&mut scenario));
            loot_box::purchase_loot_box(&mut config, payment, ts::ctx(&mut scenario));
            assert!(loot_box::get_total_boxes_sold(&config) == 1, 0);
            ts::return_shared(config);
        };

        ts::next_tx(&mut scenario, PLAYER1);
        {
            assert!(ts::has_most_recent_for_sender<LootBox>(&scenario), 1);
        };

        ts::end(scenario);
    }

    // --- WHY location = loot_box::loot_box ---
    // #[expected_failure] checks BOTH the abort code AND the module that threw it.
    // The abort originates in loot_box::loot_box (not the test module), so we
    // must declare location = loot_box::loot_box explicitly. Without it the
    // framework expects the abort to come from the test module itself and fails.
    #[test]
    #[expected_failure(abort_code = 0)]
    fun test_purchase_underpayment_fails() {
        let mut scenario = ts::begin(ADMIN);
        { loot_box::init_for_testing(ts::ctx(&mut scenario)); };

        ts::next_tx(&mut scenario, PLAYER1);
        {
            let mut config = ts::take_shared<GameConfig>(&scenario);
            // Pay only 1 MIST — far below the 100_000_000 MIST price → aborts
            let payment = coin::mint_for_testing<SUI>(1, ts::ctx(&mut scenario));
            loot_box::purchase_loot_box(&mut config, payment, ts::ctx(&mut scenario));
            ts::return_shared(config);
        };

        ts::end(scenario);
    }

    // ===== Test 3: Open Loot Box =====

    #[test]
    fun test_open_loot_box() {
        let mut scenario = ts::begin(ADMIN);
        { setup_with_random(&mut scenario); };

        // Purchase
        ts::next_tx(&mut scenario, PLAYER1);
        {
            let mut config = ts::take_shared<GameConfig>(&scenario);
            let payment    = coin::mint_for_testing<SUI>(100_000_000, ts::ctx(&mut scenario));
            loot_box::purchase_loot_box(&mut config, payment, ts::ctx(&mut scenario));
            ts::return_shared(config);
        };

        // Open
        ts::next_tx(&mut scenario, PLAYER1);
        {
            let mut config = ts::take_shared<GameConfig>(&scenario);
            let loot_box   = ts::take_from_sender<LootBox>(&scenario);
            let r          = ts::take_shared<Random>(&scenario);
            loot_box::open_loot_box(&mut config, loot_box, &r, ts::ctx(&mut scenario));
            ts::return_shared(config);
            ts::return_shared(r);
        };

        // Verify GameItem with valid stats
        ts::next_tx(&mut scenario, PLAYER1);
        {
            assert!(ts::has_most_recent_for_sender<GameItem>(&scenario), 0);
            let item = ts::take_from_sender<GameItem>(&scenario);
            let (_, rarity, power) = loot_box::get_item_stats(&item);
            assert!(rarity <= 3, 1);
            assert!(power >= 1 && power <= 50, 2);
            ts::return_to_sender(&scenario, item);
        };

        ts::end(scenario);
    }

    // ===== Test: Rarity Boundary Logic =====

    #[test]
    fun test_rarity_determination() {
        let weights = vector[60u8, 25u8, 12u8, 3u8];

        assert!(loot_box::determine_rarity_for_test(&weights,  0) == 0, 0); // Common  min
        assert!(loot_box::determine_rarity_for_test(&weights, 59) == 0, 1); // Common  max
        assert!(loot_box::determine_rarity_for_test(&weights, 60) == 1, 2); // Rare    min
        assert!(loot_box::determine_rarity_for_test(&weights, 84) == 1, 3); // Rare    max
        assert!(loot_box::determine_rarity_for_test(&weights, 85) == 2, 4); // Epic    min
        assert!(loot_box::determine_rarity_for_test(&weights, 96) == 2, 5); // Epic    max
        assert!(loot_box::determine_rarity_for_test(&weights, 97) == 3, 6); // Legendary min
        assert!(loot_box::determine_rarity_for_test(&weights, 99) == 3, 7); // Legendary max
    }

    // ===== Test 4: Transfer Item =====

    #[test]
    fun test_transfer_item() {
        let mut scenario = ts::begin(ADMIN);
        { setup_with_random(&mut scenario); };

        ts::next_tx(&mut scenario, PLAYER1);
        {
            let mut config = ts::take_shared<GameConfig>(&scenario);
            let payment    = coin::mint_for_testing<SUI>(100_000_000, ts::ctx(&mut scenario));
            loot_box::purchase_loot_box(&mut config, payment, ts::ctx(&mut scenario));
            ts::return_shared(config);
        };

        ts::next_tx(&mut scenario, PLAYER1);
        {
            let mut config = ts::take_shared<GameConfig>(&scenario);
            let loot_box   = ts::take_from_sender<LootBox>(&scenario);
            let r          = ts::take_shared<Random>(&scenario);
            loot_box::open_loot_box(&mut config, loot_box, &r, ts::ctx(&mut scenario));
            ts::return_shared(config);
            ts::return_shared(r);
        };

        // PLAYER1 transfers to PLAYER2
        ts::next_tx(&mut scenario, PLAYER1);
        {
            let item = ts::take_from_sender<GameItem>(&scenario);
            loot_box::transfer_item(item, PLAYER2, ts::ctx(&mut scenario));
        };

        // PLAYER2 should now own it
        ts::next_tx(&mut scenario, PLAYER2);
        {
            assert!(ts::has_most_recent_for_sender<GameItem>(&scenario), 0);
        };

        ts::end(scenario);
    }

    // ===== Test 5: Burn Item =====

    #[test]
    fun test_burn_item() {
        let mut scenario = ts::begin(ADMIN);
        { setup_with_random(&mut scenario); };

        ts::next_tx(&mut scenario, PLAYER1);
        {
            let mut config = ts::take_shared<GameConfig>(&scenario);
            let payment    = coin::mint_for_testing<SUI>(100_000_000, ts::ctx(&mut scenario));
            loot_box::purchase_loot_box(&mut config, payment, ts::ctx(&mut scenario));
            ts::return_shared(config);
        };

        ts::next_tx(&mut scenario, PLAYER1);
        {
            let mut config = ts::take_shared<GameConfig>(&scenario);
            let loot_box   = ts::take_from_sender<LootBox>(&scenario);
            let r          = ts::take_shared<Random>(&scenario);
            loot_box::open_loot_box(&mut config, loot_box, &r, ts::ctx(&mut scenario));
            ts::return_shared(config);
            ts::return_shared(r);
        };

        ts::next_tx(&mut scenario, PLAYER1);
        {
            let item = ts::take_from_sender<GameItem>(&scenario);
            loot_box::burn_item(item, ts::ctx(&mut scenario));
        };

        // Item must be gone
        ts::next_tx(&mut scenario, PLAYER1);
        {
            assert!(!ts::has_most_recent_for_sender<GameItem>(&scenario), 0);
        };

        ts::end(scenario);
    }

    // ===== Test: Admin — Update Weights =====

    #[test]
    fun test_update_rarity_weights() {
        let mut scenario = ts::begin(ADMIN);
        { loot_box::init_for_testing(ts::ctx(&mut scenario)); };

        ts::next_tx(&mut scenario, ADMIN);
        {
            let cap        = ts::take_from_sender<AdminCap>(&scenario);
            let mut config = ts::take_shared<GameConfig>(&scenario);
            loot_box::update_rarity_weights(
                &cap, &mut config, vector[50u8, 30u8, 15u8, 5u8], ts::ctx(&mut scenario)
            );
            let w = loot_box::get_rarity_weights(&config);
            assert!(*vector::borrow(&w, 0) == 50, 0);
            assert!(*vector::borrow(&w, 1) == 30, 1);
            assert!(*vector::borrow(&w, 2) == 15, 2);
            assert!(*vector::borrow(&w, 3) ==  5, 3);
            ts::return_to_sender(&scenario, cap);
            ts::return_shared(config);
        };

        ts::end(scenario);
    }

    #[test]
    #[expected_failure(abort_code = 1)]
    fun test_update_weights_bad_sum_fails() {
        let mut scenario = ts::begin(ADMIN);
        { loot_box::init_for_testing(ts::ctx(&mut scenario)); };

        ts::next_tx(&mut scenario, ADMIN);
        {
            let cap        = ts::take_from_sender<AdminCap>(&scenario);
            let mut config = ts::take_shared<GameConfig>(&scenario);
            // Weights sum to 99 — should abort with EInvalidWeights in loot_box::loot_box
            loot_box::update_rarity_weights(
                &cap, &mut config, vector[50u8, 30u8, 15u8, 4u8], ts::ctx(&mut scenario)
            );
            ts::return_to_sender(&scenario, cap);
            ts::return_shared(config);
        };

        ts::end(scenario);
    }

    // ===== Test: Pity System (Bonus) =====

    #[test]
    fun test_pity_counter_increments() {
        let mut scenario = ts::begin(ADMIN);
        { setup_with_random(&mut scenario); };

        let mut i = 0u64;
        while (i < 3) {
            ts::next_tx(&mut scenario, PLAYER1);
            {
                let mut config = ts::take_shared<GameConfig>(&scenario);
                let payment    = coin::mint_for_testing<SUI>(100_000_000, ts::ctx(&mut scenario));
                loot_box::purchase_loot_box(&mut config, payment, ts::ctx(&mut scenario));
                ts::return_shared(config);
            };
            ts::next_tx(&mut scenario, PLAYER1);
            {
                let mut config = ts::take_shared<GameConfig>(&scenario);
                let loot_box   = ts::take_from_sender<LootBox>(&scenario);
                let r          = ts::take_shared<Random>(&scenario);
                loot_box::open_loot_box(&mut config, loot_box, &r, ts::ctx(&mut scenario));
                ts::return_shared(config);
                ts::return_shared(r);
            };
            i = i + 1;
        };

        // Counter is 0 (got Legendary) or <= 3 (no Legendary yet)
        ts::next_tx(&mut scenario, PLAYER1);
        {
            let config = ts::take_shared<GameConfig>(&scenario);
            let count  = loot_box::get_pity_count(&config, PLAYER1);
            assert!(count <= 3, 0);
            ts::return_shared(config);
        };

        ts::end(scenario);
    }
}
