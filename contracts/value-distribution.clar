;; title: value-distribution
;; version: 1.0.0
;; summary: Distribute value recovered from waste streams back to community
;; description: Smart contract for fair and transparent distribution of recovered value

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_NOT_FOUND (err u201))
(define-constant ERR_INVALID_INPUT (err u202))
(define-constant ERR_INSUFFICIENT_FUNDS (err u203))
(define-constant ERR_ALREADY_CLAIMED (err u204))
(define-constant ERR_NOT_ELIGIBLE (err u205))
(define-constant MIN_DISTRIBUTION_AMOUNT u1000000) ;; 1 STX in microSTX
(define-constant PLATFORM_FEE_PERCENT u5) ;; 5% platform fee

;; data vars
(define-data-var total-value-pool uint u0)
(define-data-var total-distributed uint u0)
(define-data-var distribution-round uint u1)
(define-data-var platform-fee-collected uint u0)

;; data maps
;; Distribution rounds
(define-map distribution-rounds
    uint ;; round-id
    {
        total-amount: uint,
        participants-count: uint,
        amount-per-participant: uint,
        start-height: uint,
        end-height: uint,
        status: (string-ascii 20) ;; "active", "completed", "cancelled"
    }
)

;; Participant contributions and eligibility
(define-map participant-contributions
    principal
    {
        total-waste-contributed: uint,
        total-value-generated: uint,
        participation-score: uint, ;; 0-100 based on contribution quality
        last-contribution: uint,
        rounds-participated: uint
    }
)

;; Distribution claims tracking
(define-map distribution-claims
    {participant: principal, round: uint}
    {
        amount-claimed: uint,
        claim-height: uint,
        bonus-applied: uint ;; percentage bonus for high contributors
    }
)

;; Value recovery records
(define-map value-recovery-records
    uint ;; record-id
    {
        stream-id: uint,
        recovered-amount: uint,
        recovery-date: uint,
        recovery-method: (string-ascii 100),
        participants: (list 10 principal),
        verified: bool
    }
)

;; Community metrics
(define-map community-metrics
    uint ;; period (month/year)
    {
        total-waste-processed: uint,
        total-value-recovered: uint,
        active-participants: uint,
        environmental-impact: uint, ;; CO2 saved in kg
        community-benefit-score: uint
    }
)

;; Contribution weights for different activities
(define-map activity-weights
    (string-ascii 50) ;; activity-type
    {
        base-weight: uint,
        quality-multiplier: uint,
        sustainability-bonus: uint
    }
)

;; private functions
(define-private (calculate-platform-fee (amount uint))
    (/ (* amount PLATFORM_FEE_PERCENT) u100)
)

(define-private (calculate-participant-share (participant principal) (total-pool uint))
    (let (
        (contribution-data (map-get? participant-contributions participant))
        (participation-score (default-to u0 (get participation-score contribution-data)))
        (total-contributed (default-to u0 (get total-waste-contributed contribution-data)))
    )
    (if (> participation-score u0)
        (/ (* total-pool participation-score) u10000) ;; Score out of 10000 for precision
        u0))
)

(define-private (is-eligible-for-distribution (participant principal))
    (let (
        (contribution-data (map-get? participant-contributions participant))
        (participation-score (default-to u0 (get participation-score contribution-data)))
    )
    (> participation-score u10)) ;; Minimum score threshold
)

(define-private (calculate-contribution-bonus (participant principal))
    (let (
        (contribution-data (map-get? participant-contributions participant))
        (participation-score (default-to u0 (get participation-score contribution-data)))
    )
    (if (>= participation-score u80)
        u20 ;; 20% bonus for top contributors
        (if (>= participation-score u50)
            u10 ;; 10% bonus for good contributors
            u0))) ;; No bonus
)

(define-private (update-community-metrics (period uint) (waste-amount uint) (value-amount uint))
    (let (
        (current-metrics (default-to {total-waste-processed: u0, total-value-recovered: u0, active-participants: u0, environmental-impact: u0, community-benefit-score: u0}
                                    (map-get? community-metrics period)))
    )
    (map-set community-metrics period {
        total-waste-processed: (+ (get total-waste-processed current-metrics) waste-amount),
        total-value-recovered: (+ (get total-value-recovered current-metrics) value-amount),
        active-participants: (get active-participants current-metrics),
        environmental-impact: (+ (get environmental-impact current-metrics) (* waste-amount u2)), ;; Estimate 2kg CO2 saved per unit
        community-benefit-score: (get community-benefit-score current-metrics)
    }))
)

;; public functions

;; Initialize activity weights (only contract owner)
(define-public (set-activity-weight
    (activity-type (string-ascii 50))
    (base-weight uint)
    (quality-multiplier uint)
    (sustainability-bonus uint)
)
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (map-set activity-weights activity-type {
            base-weight: base-weight,
            quality-multiplier: quality-multiplier,
            sustainability-bonus: sustainability-bonus
        })
        (ok true)
    )
)

;; Record value recovery from waste streams
(define-public (record-value-recovery
    (stream-id uint)
    (recovered-amount uint)
    (recovery-method (string-ascii 100))
    (participants (list 10 principal))
)
    (let (
        (record-id (var-get distribution-round))
        (platform-fee (calculate-platform-fee recovered-amount))
        (net-amount (- recovered-amount platform-fee))
    )
        (asserts! (> recovered-amount MIN_DISTRIBUTION_AMOUNT) ERR_INVALID_INPUT)
        
        ;; Record the value recovery
        (map-set value-recovery-records record-id {
            stream-id: stream-id,
            recovered-amount: recovered-amount,
            recovery-date: block-height,
            recovery-method: recovery-method,
            participants: participants,
            verified: false
        })
        
        ;; Update value pool and platform fees
        (var-set total-value-pool (+ (var-get total-value-pool) net-amount))
        (var-set platform-fee-collected (+ (var-get platform-fee-collected) platform-fee))
        
        ;; Update community metrics
        (update-community-metrics (/ block-height u52560) u0 recovered-amount) ;; Assuming ~52560 blocks per year
        
        (ok record-id)
    )
)

;; Update participant contribution data
(define-public (update-participant-contribution
    (participant principal)
    (waste-contributed uint)
    (value-generated uint)
    (quality-score uint)
)
    (let (
        (current-data (default-to {total-waste-contributed: u0, total-value-generated: u0, participation-score: u0, last-contribution: u0, rounds-participated: u0}
                                 (map-get? participant-contributions participant)))
        (new-participation-score (if (> (+ (get participation-score current-data) quality-score) u100)
                                    u100
                                    (+ (get participation-score current-data) quality-score)))
    )
        (asserts! (or (is-eq tx-sender CONTRACT_OWNER) (is-eq tx-sender participant)) ERR_UNAUTHORIZED)
        (asserts! (<= quality-score u100) ERR_INVALID_INPUT)
        
        (map-set participant-contributions participant {
            total-waste-contributed: (+ (get total-waste-contributed current-data) waste-contributed),
            total-value-generated: (+ (get total-value-generated current-data) value-generated),
            participation-score: new-participation-score,
            last-contribution: block-height,
            rounds-participated: (get rounds-participated current-data)
        })
        
        (ok true)
    )
)

;; Start a new distribution round
(define-public (start-distribution-round
    (duration-blocks uint)
)
    (let (
        (round-id (var-get distribution-round))
        (pool-amount (var-get total-value-pool))
        (eligible-count u10) ;; Simplified - would need to count eligible participants
        (amount-per-participant (if (> eligible-count u0) (/ pool-amount eligible-count) u0))
    )
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (>= pool-amount MIN_DISTRIBUTION_AMOUNT) ERR_INSUFFICIENT_FUNDS)
        
        (map-set distribution-rounds round-id {
            total-amount: pool-amount,
            participants-count: eligible-count,
            amount-per-participant: amount-per-participant,
            start-height: block-height,
            end-height: (+ block-height duration-blocks),
            status: "active"
        })
        
        (var-set distribution-round (+ round-id u1))
        (ok round-id)
    )
)

;; Claim distribution for a specific round
(define-public (claim-distribution (round-id uint))
    (let (
        (round-data (unwrap! (map-get? distribution-rounds round-id) ERR_NOT_FOUND))
        (claim-key {participant: tx-sender, round: round-id})
        (existing-claim (map-get? distribution-claims claim-key))
        (participant-share (calculate-participant-share tx-sender (get total-amount round-data)))
        (bonus-percent (calculate-contribution-bonus tx-sender))
        (bonus-amount (/ (* participant-share bonus-percent) u100))
        (total-claim-amount (+ participant-share bonus-amount))
    )
        (asserts! (is-none existing-claim) ERR_ALREADY_CLAIMED)
        (asserts! (is-eligible-for-distribution tx-sender) ERR_NOT_ELIGIBLE)
        (asserts! (is-eq (get status round-data) "active") ERR_INVALID_INPUT)
        (asserts! (>= block-height (get start-height round-data)) ERR_INVALID_INPUT)
        (asserts! (<= block-height (get end-height round-data)) ERR_INVALID_INPUT)
        
        ;; Record the claim
        (map-set distribution-claims claim-key {
            amount-claimed: total-claim-amount,
            claim-height: block-height,
            bonus-applied: bonus-percent
        })
        
        ;; Update participant round participation
        (let (
            (current-data (unwrap! (map-get? participant-contributions tx-sender) ERR_NOT_FOUND))
        )
        (map-set participant-contributions tx-sender 
                (merge current-data {rounds-participated: (+ (get rounds-participated current-data) u1)}))
        )
        
        ;; Update totals
        (var-set total-distributed (+ (var-get total-distributed) total-claim-amount))
        (var-set total-value-pool (- (var-get total-value-pool) total-claim-amount))
        
        ;; Transfer would happen here in a real implementation
        (ok total-claim-amount)
    )
)

;; Verify value recovery record
(define-public (verify-recovery-record (record-id uint))
    (let (
        (record-data (unwrap! (map-get? value-recovery-records record-id) ERR_NOT_FOUND))
    )
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        
        (map-set value-recovery-records record-id (merge record-data {verified: true}))
        (ok true)
    )
)

;; Complete a distribution round
(define-public (complete-distribution-round (round-id uint))
    (let (
        (round-data (unwrap! (map-get? distribution-rounds round-id) ERR_NOT_FOUND))
    )
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (> block-height (get end-height round-data)) ERR_INVALID_INPUT)
        
        (map-set distribution-rounds round-id (merge round-data {status: "completed"}))
        (ok true)
    )
)

;; read only functions

(define-read-only (get-distribution-round (round-id uint))
    (map-get? distribution-rounds round-id)
)

(define-read-only (get-participant-contribution (participant principal))
    (map-get? participant-contributions participant)
)

(define-read-only (get-distribution-claim (participant principal) (round uint))
    (map-get? distribution-claims {participant: participant, round: round})
)

(define-read-only (get-value-recovery-record (record-id uint))
    (map-get? value-recovery-records record-id)
)

(define-read-only (get-community-metrics (period uint))
    (map-get? community-metrics period)
)

(define-read-only (get-activity-weight (activity-type (string-ascii 50)))
    (map-get? activity-weights activity-type)
)

(define-read-only (get-total-value-pool)
    (var-get total-value-pool)
)

(define-read-only (get-total-distributed)
    (var-get total-distributed)
)

(define-read-only (get-current-round)
    (- (var-get distribution-round) u1)
)

(define-read-only (get-platform-fee-collected)
    (var-get platform-fee-collected)
)
