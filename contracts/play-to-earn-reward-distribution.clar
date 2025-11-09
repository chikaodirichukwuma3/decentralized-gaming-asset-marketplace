;; Play-to-Earn Reward Distribution
;; A comprehensive system for distributing rewards to players, managing tournaments, guilds, and creator economy

;; Define fungible token for rewards
(define-fungible-token game-token)

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-authorized (err u201))
(define-constant err-insufficient-balance (err u202))
(define-constant err-tournament-not-found (err u203))
(define-constant err-tournament-ended (err u204))
(define-constant err-already-claimed (err u205))
(define-constant err-guild-not-found (err u206))
(define-constant err-not-guild-member (err u207))
(define-constant err-invalid-amount (err u208))
(define-constant err-reward-period-active (err u209))
(define-constant err-not-eligible (err u210))

;; Achievement types
(define-constant achievement-quest-complete u1)
(define-constant achievement-pvp-win u2)
(define-constant achievement-boss-defeat u3)
(define-constant achievement-rare-item-found u4)
(define-constant achievement-milestone-reached u5)

;; Data Variables
(define-data-var total-rewards-distributed uint u0)
(define-data-var reward-pool-balance uint u0)
(define-data-var tournament-id-nonce uint u0)
(define-data-var guild-id-nonce uint u0)
(define-data-var base-reward-multiplier uint u100) ;; 1.0x in basis points
(define-data-var min-play-time-for-rewards uint u144) ;; ~1 day in blocks

;; Data Maps

;; Player reward tracking
(define-map player-rewards
  principal
  {
    total-earned: uint,
    total-claimed: uint,
    pending-rewards: uint,
    skill-rating: uint,
    play-time: uint,
    achievements-count: uint,
    last-claim-block: uint
  }
)

;; Achievement rewards
(define-map achievement-rewards
  uint ;; achievement-type
  uint ;; reward-amount
)

;; Player achievements
(define-map player-achievements
  {player: principal, achievement-id: uint}
  {
    unlocked-at: uint,
    claimed: bool
  }
)

;; Tournament management
(define-map tournaments
  uint ;; tournament-id
  {
    name: (string-ascii 64),
    prize-pool: uint,
    entry-fee: uint,
    start-block: uint,
    end-block: uint,
    organizer: principal,
    is-active: bool,
    participants-count: uint
  }
)

(define-map tournament-participants
  {tournament-id: uint, player: principal}
  {
    rank: uint,
    score: uint,
    prize-claimed: bool
  }
)

;; Guild system
(define-map guilds
  uint ;; guild-id
  {
    name: (string-ascii 64),
    leader: principal,
    treasury: uint,
    member-count: uint,
    total-earnings: uint,
    created-at: uint
  }
)

(define-map guild-members
  {guild-id: uint, member: principal}
  {
    joined-at: uint,
    contribution: uint,
    earnings-share: uint,
    is-active: bool
  }
)

;; Creator rewards
(define-map content-creators
  principal
  {
    total-views: uint,
    total-rewards: uint,
    engagement-score: uint,
    last-payout: uint,
    is-verified: bool
  }
)

(define-map creator-revenue-share
  {creator: principal, period: uint}
  {
    views: uint,
    rewards: uint,
    claimed: bool
  }
)

;; Private Functions

(define-private (calculate-skill-bonus (skill-rating uint))
  (if (>= skill-rating u1000)
    u200 ;; 2x multiplier for high skill
    (if (>= skill-rating u500)
      u150 ;; 1.5x multiplier
      (if (>= skill-rating u250)
        u125 ;; 1.25x multiplier
        u100))) ;; 1x base multiplier
)

(define-private (calculate-time-bonus (play-time uint))
  (if (>= play-time u1000)
    u150
    (if (>= play-time u500)
      u125
      u100))
)

;; Public Functions

;; Initialize reward pool
(define-public (fund-reward-pool (amount uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (var-set reward-pool-balance (+ (var-get reward-pool-balance) amount))
    (ok true)
  )
)

;; Register player for rewards
(define-public (register-player)
  (begin
    (map-set player-rewards tx-sender {
      total-earned: u0,
      total-claimed: u0,
      pending-rewards: u0,
      skill-rating: u100,
      play-time: u0,
      achievements-count: u0,
      last-claim-block: stacks-block-height
    })
    (ok true)
  )
)

;; Award rewards for gameplay
(define-public (award-gameplay-reward (player principal) (base-amount uint) (time-played uint))
  (let (
    (player-data (default-to 
      {total-earned: u0, total-claimed: u0, pending-rewards: u0, skill-rating: u100, 
       play-time: u0, achievements-count: u0, last-claim-block: u0}
      (map-get? player-rewards player)))
    (skill-bonus (calculate-skill-bonus (get skill-rating player-data)))
    (time-bonus (calculate-time-bonus (get play-time player-data)))
    (total-multiplier (/ (+ skill-bonus time-bonus) u2))
    (final-reward (/ (* base-amount total-multiplier) u100))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set player-rewards player
      (merge player-data {
        total-earned: (+ (get total-earned player-data) final-reward),
        pending-rewards: (+ (get pending-rewards player-data) final-reward),
        play-time: (+ (get play-time player-data) time-played)
      })
    )
    (try! (ft-mint? game-token final-reward player))
    (var-set total-rewards-distributed (+ (var-get total-rewards-distributed) final-reward))
    (ok final-reward)
  )
)

;; Claim pending rewards
(define-public (claim-rewards)
  (let (
    (player-data (unwrap! (map-get? player-rewards tx-sender) err-not-authorized))
    (pending (get pending-rewards player-data))
  )
    (asserts! (> pending u0) err-insufficient-balance)
    (asserts! (>= (get play-time player-data) (var-get min-play-time-for-rewards)) err-not-eligible)
    (try! (as-contract (stx-transfer? pending tx-sender tx-sender)))
    (map-set player-rewards tx-sender
      (merge player-data {
        total-claimed: (+ (get total-claimed player-data) pending),
        pending-rewards: u0,
        last-claim-block: stacks-block-height
      })
    )
    (ok pending)
  )
)

;; Configure achievement rewards
(define-public (set-achievement-reward (achievement-type uint) (reward-amount uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set achievement-rewards achievement-type reward-amount)
    (ok true)
  )
)

;; Unlock achievement for player
(define-public (unlock-achievement (player principal) (achievement-id uint))
  (let (
    (player-data (unwrap! (map-get? player-rewards player) err-not-authorized))
    (reward-amount (default-to u0 (map-get? achievement-rewards achievement-id)))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set player-achievements {player: player, achievement-id: achievement-id}
      {
        unlocked-at: stacks-block-height,
        claimed: false
      }
    )
    (map-set player-rewards player
      (merge player-data {
        achievements-count: (+ (get achievements-count player-data) u1),
        pending-rewards: (+ (get pending-rewards player-data) reward-amount)
      })
    )
    (ok true)
  )
)

;; Create tournament
(define-public (create-tournament (name (string-ascii 64)) (prize-pool uint) 
  (entry-fee uint) (duration uint))
  (let ((new-tournament-id (+ (var-get tournament-id-nonce) u1)))
    (try! (stx-transfer? prize-pool tx-sender (as-contract tx-sender)))
    (map-set tournaments new-tournament-id {
      name: name,
      prize-pool: prize-pool,
      entry-fee: entry-fee,
      start-block: stacks-block-height,
      end-block: (+ stacks-block-height duration),
      organizer: tx-sender,
      is-active: true,
      participants-count: u0
    })
    (var-set tournament-id-nonce new-tournament-id)
    (ok new-tournament-id)
  )
)

;; Join tournament
(define-public (join-tournament (tournament-id uint))
  (let (
    (tournament (unwrap! (map-get? tournaments tournament-id) err-tournament-not-found))
  )
    (asserts! (get is-active tournament) err-tournament-ended)
    (asserts! (< stacks-block-height (get end-block tournament)) err-tournament-ended)
    (try! (stx-transfer? (get entry-fee tournament) tx-sender (as-contract tx-sender)))
    (map-set tournament-participants {tournament-id: tournament-id, player: tx-sender}
      {
        rank: u0,
        score: u0,
        prize-claimed: false
      }
    )
    (map-set tournaments tournament-id
      (merge tournament {
        participants-count: (+ (get participants-count tournament) u1),
        prize-pool: (+ (get prize-pool tournament) (get entry-fee tournament))
      })
    )
    (ok true)
  )
)

;; Submit tournament results and claim prize
(define-public (claim-tournament-prize (tournament-id uint) (rank uint))
  (let (
    (tournament (unwrap! (map-get? tournaments tournament-id) err-tournament-not-found))
    (participant (unwrap! (map-get? tournament-participants 
      {tournament-id: tournament-id, player: tx-sender}) err-not-authorized))
    (prize-amount (if (is-eq rank u1)
      (/ (* (get prize-pool tournament) u50) u100) ;; 50% for 1st
      (if (is-eq rank u2)
        (/ (* (get prize-pool tournament) u30) u100) ;; 30% for 2nd
        (if (is-eq rank u3)
          (/ (* (get prize-pool tournament) u20) u100) ;; 20% for 3rd
          u0))))
  )
    (asserts! (>= stacks-block-height (get end-block tournament)) err-reward-period-active)
    (asserts! (not (get prize-claimed participant)) err-already-claimed)
    (asserts! (> prize-amount u0) err-invalid-amount)
    (try! (as-contract (stx-transfer? prize-amount tx-sender tx-sender)))
    (map-set tournament-participants {tournament-id: tournament-id, player: tx-sender}
      (merge participant {
        rank: rank,
        prize-claimed: true
      })
    )
    (ok prize-amount)
  )
)

;; Create guild
(define-public (create-guild (name (string-ascii 64)))
  (let ((new-guild-id (+ (var-get guild-id-nonce) u1)))
    (map-set guilds new-guild-id {
      name: name,
      leader: tx-sender,
      treasury: u0,
      member-count: u1,
      total-earnings: u0,
      created-at: stacks-block-height
    })
    (map-set guild-members {guild-id: new-guild-id, member: tx-sender}
      {
        joined-at: stacks-block-height,
        contribution: u0,
        earnings-share: u0,
        is-active: true
      }
    )
    (var-set guild-id-nonce new-guild-id)
    (ok new-guild-id)
  )
)

;; Join guild
(define-public (join-guild (guild-id uint))
  (let ((guild (unwrap! (map-get? guilds guild-id) err-guild-not-found)))
    (map-set guild-members {guild-id: guild-id, member: tx-sender}
      {
        joined-at: stacks-block-height,
        contribution: u0,
        earnings-share: u0,
        is-active: true
      }
    )
    (map-set guilds guild-id
      (merge guild {
        member-count: (+ (get member-count guild) u1)
      })
    )
    (ok true)
  )
)

;; Contribute to guild treasury
(define-public (contribute-to-guild (guild-id uint) (amount uint))
  (let (
    (guild (unwrap! (map-get? guilds guild-id) err-guild-not-found))
    (member-data (unwrap! (map-get? guild-members 
      {guild-id: guild-id, member: tx-sender}) err-not-guild-member))
  )
    (asserts! (get is-active member-data) err-not-guild-member)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (map-set guilds guild-id
      (merge guild {
        treasury: (+ (get treasury guild) amount)
      })
    )
    (map-set guild-members {guild-id: guild-id, member: tx-sender}
      (merge member-data {
        contribution: (+ (get contribution member-data) amount)
      })
    )
    (ok true)
  )
)

;; Distribute guild earnings
(define-public (distribute-guild-earnings (guild-id uint) (member principal) (amount uint))
  (let (
    (guild (unwrap! (map-get? guilds guild-id) err-guild-not-found))
    (member-data (unwrap! (map-get? guild-members 
      {guild-id: guild-id, member: member}) err-not-guild-member))
  )
    (asserts! (is-eq tx-sender (get leader guild)) err-not-authorized)
    (asserts! (<= amount (get treasury guild)) err-insufficient-balance)
    (try! (as-contract (stx-transfer? amount tx-sender member)))
    (map-set guilds guild-id
      (merge guild {
        treasury: (- (get treasury guild) amount),
        total-earnings: (+ (get total-earnings guild) amount)
      })
    )
    (map-set guild-members {guild-id: guild-id, member: member}
      (merge member-data {
        earnings-share: (+ (get earnings-share member-data) amount)
      })
    )
    (ok true)
  )
)

;; Register content creator
(define-public (register-creator)
  (begin
    (map-set content-creators tx-sender {
      total-views: u0,
      total-rewards: u0,
      engagement-score: u0,
      last-payout: stacks-block-height,
      is-verified: false
    })
    (ok true)
  )
)

;; Track creator engagement
(define-public (track-creator-views (creator principal) (views uint))
  (let (
    (creator-data (unwrap! (map-get? content-creators creator) err-not-authorized))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set content-creators creator
      (merge creator-data {
        total-views: (+ (get total-views creator-data) views),
        engagement-score: (+ (get engagement-score creator-data) views)
      })
    )
    (ok true)
  )
)

;; Distribute creator rewards
(define-public (distribute-creator-rewards (creator principal) (amount uint))
  (let (
    (creator-data (unwrap! (map-get? content-creators creator) err-not-authorized))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (try! (as-contract (stx-transfer? amount tx-sender creator)))
    (map-set content-creators creator
      (merge creator-data {
        total-rewards: (+ (get total-rewards creator-data) amount),
        last-payout: stacks-block-height
      })
    )
    (ok true)
  )
)

;; Read-Only Functions

(define-read-only (get-player-rewards (player principal))
  (ok (map-get? player-rewards player))
)

(define-read-only (get-player-achievement (player principal) (achievement-id uint))
  (ok (map-get? player-achievements {player: player, achievement-id: achievement-id}))
)

(define-read-only (get-tournament (tournament-id uint))
  (ok (map-get? tournaments tournament-id))
)

(define-read-only (get-tournament-participant (tournament-id uint) (player principal))
  (ok (map-get? tournament-participants {tournament-id: tournament-id, player: player}))
)

(define-read-only (get-guild (guild-id uint))
  (ok (map-get? guilds guild-id))
)

(define-read-only (get-guild-member (guild-id uint) (member principal))
  (ok (map-get? guild-members {guild-id: guild-id, member: member}))
)

(define-read-only (get-creator-stats (creator principal))
  (ok (map-get? content-creators creator))
)

(define-read-only (get-total-rewards-distributed)
  (ok (var-get total-rewards-distributed))
)

(define-read-only (get-reward-pool-balance)
  (ok (var-get reward-pool-balance))
)

(define-read-only (get-achievement-reward (achievement-type uint))
  (ok (map-get? achievement-rewards achievement-type))
)

