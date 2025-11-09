;; NFT Gaming Asset Standard
;; A comprehensive smart contract for managing gaming NFTs with marketplace functionality

;; Define the NFT
(define-non-fungible-token gaming-asset uint)

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-token-owner (err u101))
(define-constant err-listing-not-found (err u102))
(define-constant err-insufficient-funds (err u103))
(define-constant err-token-not-found (err u104))
(define-constant err-already-listed (err u105))
(define-constant err-rental-active (err u106))
(define-constant err-rental-not-found (err u107))
(define-constant err-invalid-price (err u108))
(define-constant err-invalid-duration (err u109))
(define-constant err-self-transfer (err u110))

;; Rarity levels
(define-constant rarity-common u1)
(define-constant rarity-uncommon u2)
(define-constant rarity-rare u3)
(define-constant rarity-epic u4)
(define-constant rarity-legendary u5)

;; Data Variables
(define-data-var token-id-nonce uint u0)
(define-data-var platform-fee-percentage uint u250) ;; 2.5% (basis points)
(define-data-var total-assets-minted uint u0)
(define-data-var total-marketplace-volume uint u0)

;; Data Maps
(define-map asset-metadata
  uint
  {
    name: (string-ascii 64),
    rarity: uint,
    attack: uint,
    defense: uint,
    game-id: (string-ascii 32),
    minter: principal,
    mint-time: uint
  }
)

(define-map marketplace-listings
  uint
  {
    seller: principal,
    price: uint,
    listed-at: uint
  }
)

(define-map rental-listings
  uint
  {
    owner: principal,
    renter: (optional principal),
    price-per-block: uint,
    rental-start: (optional uint),
    rental-duration: uint,
    is-active: bool
  }
)

(define-map loot-box-config
  uint ;; box-id
  {
    price: uint,
    common-chance: uint,
    uncommon-chance: uint,
    rare-chance: uint,
    epic-chance: uint,
    legendary-chance: uint
  }
)

(define-map user-stats
  principal
  {
    assets-owned: uint,
    total-spent: uint,
    total-earned: uint,
    items-traded: uint
  }
)

;; Private Functions
(define-private (update-user-stats (user principal) (spent uint) (earned uint))
  (let ((current-stats (default-to 
    {assets-owned: u0, total-spent: u0, total-earned: u0, items-traded: u0}
    (map-get? user-stats user))))
    (map-set user-stats user
      (merge current-stats {
        total-spent: (+ (get total-spent current-stats) spent),
        total-earned: (+ (get total-earned current-stats) earned),
        items-traded: (+ (get items-traded current-stats) u1)
      })
    )
  )
)

;; Public Functions

;; Mint a new gaming asset
(define-public (mint-asset (name (string-ascii 64)) (rarity uint) (attack uint) (defense uint) (game-id (string-ascii 32)))
  (let ((new-token-id (+ (var-get token-id-nonce) u1)))
    (asserts! (or (is-eq rarity rarity-common)
                   (is-eq rarity rarity-uncommon)
                   (is-eq rarity rarity-rare)
                   (is-eq rarity rarity-epic)
                   (is-eq rarity rarity-legendary)) err-invalid-price)
    (try! (nft-mint? gaming-asset new-token-id tx-sender))
    (map-set asset-metadata new-token-id {
      name: name,
      rarity: rarity,
      attack: attack,
      defense: defense,
      game-id: game-id,
      minter: tx-sender,
      mint-time: stacks-block-height
    })
    (var-set token-id-nonce new-token-id)
    (var-set total-assets-minted (+ (var-get total-assets-minted) u1))
    (ok new-token-id)
  )
)

;; Transfer asset
(define-public (transfer-asset (token-id uint) (sender principal) (recipient principal))
  (begin
    (asserts! (is-eq tx-sender sender) err-not-token-owner)
    (asserts! (not (is-eq sender recipient)) err-self-transfer)
    (asserts! (is-none (map-get? marketplace-listings token-id)) err-already-listed)
    (try! (nft-transfer? gaming-asset token-id sender recipient))
    (ok true)
  )
)

;; List asset for sale
(define-public (list-for-sale (token-id uint) (price uint))
  (let ((asset-owner (unwrap! (nft-get-owner? gaming-asset token-id) err-token-not-found)))
    (asserts! (is-eq tx-sender asset-owner) err-not-token-owner)
    (asserts! (> price u0) err-invalid-price)
    (asserts! (is-none (map-get? marketplace-listings token-id)) err-already-listed)
    (map-set marketplace-listings token-id {
      seller: tx-sender,
      price: price,
      listed-at: stacks-block-height
    })
    (ok true)
  )
)

;; Cancel marketplace listing
(define-public (cancel-listing (token-id uint))
  (let ((listing (unwrap! (map-get? marketplace-listings token-id) err-listing-not-found)))
    (asserts! (is-eq tx-sender (get seller listing)) err-not-token-owner)
    (map-delete marketplace-listings token-id)
    (ok true)
  )
)

;; Buy asset from marketplace
(define-public (buy-asset (token-id uint))
  (let (
    (listing (unwrap! (map-get? marketplace-listings token-id) err-listing-not-found))
    (price (get price listing))
    (seller (get seller listing))
    (platform-fee (/ (* price (var-get platform-fee-percentage)) u10000))
    (seller-proceeds (- price platform-fee))
  )
    (asserts! (not (is-eq tx-sender seller)) err-self-transfer)
    (try! (stx-transfer? price tx-sender seller))
    (try! (nft-transfer? gaming-asset token-id seller tx-sender))
    (map-delete marketplace-listings token-id)
    (update-user-stats tx-sender price u0)
    (update-user-stats seller u0 seller-proceeds)
    (var-set total-marketplace-volume (+ (var-get total-marketplace-volume) price))
    (ok true)
  )
)

;; List asset for rental
(define-public (list-for-rental (token-id uint) (price-per-block uint) (duration uint))
  (let ((asset-owner (unwrap! (nft-get-owner? gaming-asset token-id) err-token-not-found)))
    (asserts! (is-eq tx-sender asset-owner) err-not-token-owner)
    (asserts! (> price-per-block u0) err-invalid-price)
    (asserts! (> duration u0) err-invalid-duration)
    (map-set rental-listings token-id {
      owner: tx-sender,
      renter: none,
      price-per-block: price-per-block,
      rental-start: none,
      rental-duration: duration,
      is-active: false
    })
    (ok true)
  )
)

;; Rent an asset
(define-public (rent-asset (token-id uint))
  (let (
    (rental (unwrap! (map-get? rental-listings token-id) err-rental-not-found))
    (total-cost (* (get price-per-block rental) (get rental-duration rental)))
  )
    (asserts! (not (get is-active rental)) err-rental-active)
    (asserts! (not (is-eq tx-sender (get owner rental))) err-self-transfer)
    (try! (stx-transfer? total-cost tx-sender (get owner rental)))
    (map-set rental-listings token-id
      (merge rental {
        renter: (some tx-sender),
        rental-start: (some stacks-block-height),
        is-active: true
      })
    )
    (ok true)
  )
)

;; End rental
(define-public (end-rental (token-id uint))
  (let ((rental (unwrap! (map-get? rental-listings token-id) err-rental-not-found)))
    (asserts! (get is-active rental) err-rental-not-found)
    (asserts! (or (is-eq tx-sender (get owner rental))
                   (is-eq (some tx-sender) (get renter rental))) err-not-token-owner)
    (map-set rental-listings token-id
      (merge rental {
        renter: none,
        rental-start: none,
        is-active: false
      })
    )
    (ok true)
  )
)

;; Configure loot box
(define-public (configure-loot-box (box-id uint) (price uint) 
  (common uint) (uncommon uint) (rare uint) (epic uint) (legendary uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (+ common (+ uncommon (+ rare (+ epic legendary)))) u10000) err-invalid-price)
    (map-set loot-box-config box-id {
      price: price,
      common-chance: common,
      uncommon-chance: uncommon,
      rare-chance: rare,
      epic-chance: epic,
      legendary-chance: legendary
    })
    (ok true)
  )
)

;; Open loot box (simplified random based on block height)
(define-public (open-loot-box (box-id uint) (asset-name (string-ascii 64)) (game-id (string-ascii 32)))
  (let (
    (config (unwrap! (map-get? loot-box-config box-id) err-listing-not-found))
    (random-seed (mod stacks-block-height u10000))
    (determined-rarity 
      (if (< random-seed (get legendary-chance config))
        rarity-legendary
        (if (< random-seed (+ (get legendary-chance config) (get epic-chance config)))
          rarity-epic
          (if (< random-seed (+ (get legendary-chance config) (+ (get epic-chance config) (get rare-chance config))))
            rarity-rare
            (if (< random-seed (+ (get legendary-chance config) (+ (get epic-chance config) (+ (get rare-chance config) (get uncommon-chance config)))))
              rarity-uncommon
              rarity-common
            )
          )
        )
      )
    )
    (base-stats (if (is-eq determined-rarity rarity-legendary) u100
                 (if (is-eq determined-rarity rarity-epic) u80
                 (if (is-eq determined-rarity rarity-rare) u60
                 (if (is-eq determined-rarity rarity-uncommon) u40 u20)))))
  )
    (try! (stx-transfer? (get price config) tx-sender contract-owner))
    (mint-asset asset-name determined-rarity base-stats base-stats game-id)
  )
)

;; Read-Only Functions

(define-read-only (get-asset-metadata (token-id uint))
  (ok (map-get? asset-metadata token-id))
)

(define-read-only (get-asset-owner (token-id uint))
  (ok (nft-get-owner? gaming-asset token-id))
)

(define-read-only (get-listing (token-id uint))
  (ok (map-get? marketplace-listings token-id))
)

(define-read-only (get-rental-info (token-id uint))
  (ok (map-get? rental-listings token-id))
)

(define-read-only (get-user-stats (user principal))
  (ok (map-get? user-stats user))
)

(define-read-only (get-total-assets-minted)
  (ok (var-get total-assets-minted))
)

(define-read-only (get-marketplace-volume)
  (ok (var-get total-marketplace-volume))
)

(define-read-only (get-platform-fee)
  (ok (var-get platform-fee-percentage))
)

(define-read-only (get-loot-box-config (box-id uint))
  (ok (map-get? loot-box-config box-id))
)

