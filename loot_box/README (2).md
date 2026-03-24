# Loot Box System — Sui Move

## Hackathon Problem #2: Gaming

---

## Project Structure

```
loot_box/
├── Move.toml                    # Package manifest
├── sources/
│   └── loot_box.move            # Main contract (all 7 functions + pity bonus)
└── tests/
    └── loot_box_tests.move      # Full test suite (5 required scenarios)
```

---

## Prerequisites

### 1. Install Rust

```bash
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh
source ~/.cargo/env
```

### 2. Install Sui CLI

```bash
cargo install --locked --git https://github.com/MystenLabs/sui.git \
  --branch devnet sui

# Verify
sui --version
```

### 3. Set up a wallet and get test SUI

```bash
# Generate a new keypair
sui client new-address ed25519

# Point to testnet
sui client new-env --alias testnet --rpc https://fullnode.testnet.sui.io:443
sui client switch --env testnet

# Fund from faucet
sui client faucet
```

---

## Build

```bash
# From the project root (where Move.toml lives)
cd loot_box

sui move build
```

Expected output:

```
BUILDING loot_box
Successfully verified dependencies on-chain against source.
Build Successful
```

---

## Test

```bash
sui move test
```

Expected output:

```
Running Move unit tests
[ PASS ] loot_box::loot_box_tests::test_init_game
[ PASS ] loot_box::loot_box_tests::test_purchase_loot_box
[ PASS ] loot_box::loot_box_tests::test_purchase_underpayment_fails
[ PASS ] loot_box::loot_box_tests::test_open_loot_box_common
[ PASS ] loot_box::loot_box_tests::test_rarity_determination
[ PASS ] loot_box::loot_box_tests::test_transfer_item
[ PASS ] loot_box::loot_box_tests::test_burn_item
[ PASS ] loot_box::loot_box_tests::test_update_rarity_weights
[ PASS ] loot_box::loot_box_tests::test_update_weights_bad_sum_fails
[ PASS ] loot_box::loot_box_tests::test_pity_counter_increments
Test result: OK. 10 passed; 0 failed; 0 filtered out
```

---

## Deploy to Testnet

```bash
sui client publish --gas-budget 200000000
```

After publishing, note the output:

- **Package ID** — the address of your deployed module
- **GameConfig Object ID** — the shared config object
- **AdminCap Object ID** — your admin capability

Save these values:

```bash
export PACKAGE_ID=0x<YOUR_PACKAGE_ID>
export CONFIG_ID=0x<YOUR_GAME_CONFIG_ID>
export ADMIN_CAP_ID=0x<YOUR_ADMIN_CAP_ID>
```

---

## Interact via CLI

### Purchase a Loot Box

```bash
sui client call \
  --package $PACKAGE_ID \
  --module loot_box \
  --function purchase_loot_box \
  --args $CONFIG_ID \
         "<YOUR_COIN_OBJECT_ID>" \
  --gas-budget 10000000
```

> Tip: Find your SUI coin objects with `sui client objects`

### Open a Loot Box

```bash
# The Random object lives at 0x8 on all Sui networks
sui client call \
  --package $PACKAGE_ID \
  --module loot_box \
  --function open_loot_box \
  --args $CONFIG_ID \
         "<YOUR_LOOT_BOX_OBJECT_ID>" \
         "0x8" \
  --gas-budget 10000000
```

### Transfer a GameItem

```bash
sui client call \
  --package $PACKAGE_ID \
  --module loot_box \
  --function transfer_item \
  --args "<GAME_ITEM_OBJECT_ID>" \
         "<RECIPIENT_ADDRESS>" \
  --gas-budget 10000000
```

### Burn a GameItem

```bash
sui client call \
  --package $PACKAGE_ID \
  --module loot_box \
  --function burn_item \
  --args "<GAME_ITEM_OBJECT_ID>" \
  --gas-budget 10000000
```

### Update Rarity Weights (Admin only)

```bash
# New weights must sum to 100 — format: [Common, Rare, Epic, Legendary]
sui client call \
  --package $PACKAGE_ID \
  --module loot_box \
  --function update_rarity_weights \
  --args $ADMIN_CAP_ID \
         $CONFIG_ID \
         "[50, 30, 15, 5]" \
  --gas-budget 10000000
```

---

## Design Decisions

### Why `entry` (not `public entry`) for `open_loot_box`?

If the function were `public entry`, an attacker could call it inside a
Programmable Transaction Block (PTB) that **aborts unless the result is
Legendary**. Because Sui rolls back aborted transactions for free, they could
keep retrying at no cost until they get a Legendary drop. Making it `entry`
prevents composability — the function cannot be called from within another
Move function, only directly from a transaction.

### Why create `RandomGenerator` inside `open_loot_box`?

Passing a `RandomGenerator` as a function argument allows an attacker to
inspect or predict the generator state before calling the function. Creating
it fresh inside the function ties the entropy to the specific transaction,
making prediction impossible.

### Pity System with Dynamic Fields

Player-specific pity counters are stored as dynamic fields on `GameConfig`,
keyed by the player's address. This avoids creating a separate per-player
object and keeps all state centralized on the shared config.

---

## Rarity Distribution

| Tier      | Weight | Drop Rate | Roll Range | Power Range |
| --------- | ------ | --------- | ---------- | ----------- |
| Common    | 60     | 60%       | 0 – 59     | 1 – 10      |
| Rare      | 25     | 25%       | 60 – 84    | 11 – 25     |
| Epic      | 12     | 12%       | 85 – 96    | 26 – 40     |
| Legendary | 3      | 3%        | 97 – 99    | 41 – 50     |

---

## Evaluation Checklist

- [x] **Secure Randomness (35%)** — `open_loot_box` is `entry`, uses
      `sui::random::Random` from `0x8`, generator created inside function
- [x] **Correctness (30%)** — Full object lifecycle: purchase → open → burn/transfer
- [x] **Events (15%)** — `LootBoxOpened` emits item_id, rarity, power, owner
- [x] **Code Quality (20%)** — Comments, clean structure, full test suite
- [x] **Bonus** — Pity system using dynamic fields (guarantee Legendary at 30 boxes)
