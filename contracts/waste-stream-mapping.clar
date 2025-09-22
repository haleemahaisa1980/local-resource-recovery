;; title: waste-stream-mapping
;; version: 1.0.0
;; summary: Map and analyze local waste streams for recovery opportunities
;; description: Smart contract for tracking waste streams, collection points, and recovery opportunities

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_NOT_FOUND (err u101))
(define-constant ERR_INVALID_INPUT (err u102))
(define-constant ERR_ALREADY_EXISTS (err u103))

;; data vars
(define-data-var next-stream-id uint u1)
(define-data-var total-waste-tracked uint u0)
(define-data-var total-value-recovered uint u0)

;; data maps
;; Waste stream mapping
(define-map waste-streams
    uint ;; stream-id
    {
        location: (string-ascii 100),
        waste-type: (string-ascii 50),
        estimated-volume: uint,
        recovery-potential: uint, ;; percentage (0-100)
        collection-schedule: (string-ascii 20),
        reporter: principal,
        timestamp: uint,
        status: (string-ascii 20) ;; "active", "inactive", "recovered"
    }
)

;; Collection points mapping
(define-map collection-points
    (string-ascii 100) ;; location
    {
        coordinator: principal,
        capacity: uint,
        current-volume: uint,
        last-collection: uint,
        total-collections: uint
    }
)

;; Waste materials catalog
(define-map material-values
    (string-ascii 50) ;; material-type
    {
        recovery-rate: uint, ;; percentage recoverable
        value-per-unit: uint, ;; in microSTX
        processing-cost: uint,
        demand-level: uint ;; 1-5 scale
    }
)

;; Recovery opportunities
(define-map recovery-opportunities
    uint ;; opportunity-id
    {
        stream-id: uint,
        material-type: (string-ascii 50),
        estimated-value: uint,
        processing-requirements: (string-ascii 200),
        timeline: uint, ;; days
        status: (string-ascii 20)
    }
)

;; User participation tracking
(define-map participant-stats
    principal
    {
        streams-reported: uint,
        total-waste-mapped: uint,
        accuracy-score: uint, ;; 0-100
        last-activity: uint
    }
)

;; private functions
(define-private (is-valid-percentage (value uint))
    (and (>= value u0) (<= value u100))
)

(define-private (is-authorized (sender principal))
    (or (is-eq sender CONTRACT_OWNER) 
        (> (default-to u0 (get streams-reported (map-get? participant-stats sender))) u0))
)

(define-private (calculate-recovery-value (volume uint) (material-type (string-ascii 50)))
    (let (
        (material-data (map-get? material-values material-type))
        (recovery-rate (default-to u0 (get recovery-rate material-data)))
        (value-per-unit (default-to u0 (get value-per-unit material-data)))
    )
    (* (* volume recovery-rate) value-per-unit))
)

;; public functions

;; Initialize material values (only contract owner)
(define-public (set-material-value 
    (material-type (string-ascii 50))
    (recovery-rate uint)
    (value-per-unit uint)
    (processing-cost uint)
    (demand-level uint)
)
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (is-valid-percentage recovery-rate) ERR_INVALID_INPUT)
        (asserts! (and (>= demand-level u1) (<= demand-level u5)) ERR_INVALID_INPUT)
        (map-set material-values material-type {
            recovery-rate: recovery-rate,
            value-per-unit: value-per-unit,
            processing-cost: processing-cost,
            demand-level: demand-level
        })
        (ok true)
    )
)

;; Register a new waste stream
(define-public (register-waste-stream
    (location (string-ascii 100))
    (waste-type (string-ascii 50))
    (estimated-volume uint)
    (recovery-potential uint)
    (collection-schedule (string-ascii 20))
)
    (let (
        (stream-id (var-get next-stream-id))
        (current-stats (default-to {streams-reported: u0, total-waste-mapped: u0, accuracy-score: u50, last-activity: u0} 
                                   (map-get? participant-stats tx-sender)))
    )
        (asserts! (> estimated-volume u0) ERR_INVALID_INPUT)
        (asserts! (is-valid-percentage recovery-potential) ERR_INVALID_INPUT)
        
        ;; Create waste stream record
        (map-set waste-streams stream-id {
            location: location,
            waste-type: waste-type,
            estimated-volume: estimated-volume,
            recovery-potential: recovery-potential,
            collection-schedule: collection-schedule,
            reporter: tx-sender,
            timestamp: block-height,
            status: "active"
        })
        
        ;; Update participant stats
        (map-set participant-stats tx-sender {
            streams-reported: (+ (get streams-reported current-stats) u1),
            total-waste-mapped: (+ (get total-waste-mapped current-stats) estimated-volume),
            accuracy-score: (get accuracy-score current-stats),
            last-activity: block-height
        })
        
        ;; Update global counters
        (var-set next-stream-id (+ stream-id u1))
        (var-set total-waste-tracked (+ (var-get total-waste-tracked) estimated-volume))
        
        (ok stream-id)
    )
)

;; Register collection point
(define-public (register-collection-point
    (location (string-ascii 100))
    (capacity uint)
)
    (begin
        (asserts! (> capacity u0) ERR_INVALID_INPUT)
        (asserts! (is-none (map-get? collection-points location)) ERR_ALREADY_EXISTS)
        
        (map-set collection-points location {
            coordinator: tx-sender,
            capacity: capacity,
            current-volume: u0,
            last-collection: u0,
            total-collections: u0
        })
        (ok true)
    )
)

;; Update collection point status
(define-public (update-collection-status
    (location (string-ascii 100))
    (collected-volume uint)
)
    (let (
        (point-data (unwrap! (map-get? collection-points location) ERR_NOT_FOUND))
    )
        (asserts! (is-eq tx-sender (get coordinator point-data)) ERR_UNAUTHORIZED)
        
        (map-set collection-points location {
            coordinator: (get coordinator point-data),
            capacity: (get capacity point-data),
            current-volume: (if (>= collected-volume (get current-volume point-data)) 
                               u0 
                               (- (get current-volume point-data) collected-volume)),
            last-collection: block-height,
            total-collections: (+ (get total-collections point-data) u1)
        })
        (ok true)
    )
)

;; Create recovery opportunity
(define-public (create-recovery-opportunity
    (stream-id uint)
    (material-type (string-ascii 50))
    (processing-requirements (string-ascii 200))
    (timeline uint)
)
    (let (
        (stream-data (unwrap! (map-get? waste-streams stream-id) ERR_NOT_FOUND))
        (estimated-value (calculate-recovery-value (get estimated-volume stream-data) material-type))
        (opportunity-id (var-get next-stream-id))
    )
        (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
        
        (map-set recovery-opportunities opportunity-id {
            stream-id: stream-id,
            material-type: material-type,
            estimated-value: estimated-value,
            processing-requirements: processing-requirements,
            timeline: timeline,
            status: "pending"
        })
        
        (ok opportunity-id)
    )
)

;; Update waste stream status
(define-public (update-stream-status
    (stream-id uint)
    (new-status (string-ascii 20))
)
    (let (
        (stream-data (unwrap! (map-get? waste-streams stream-id) ERR_NOT_FOUND))
    )
        (asserts! (or (is-eq tx-sender (get reporter stream-data)) (is-eq tx-sender CONTRACT_OWNER)) ERR_UNAUTHORIZED)
        
        (map-set waste-streams stream-id (merge stream-data {status: new-status}))
        (ok true)
    )
)

;; read only functions

(define-read-only (get-waste-stream (stream-id uint))
    (map-get? waste-streams stream-id)
)

(define-read-only (get-collection-point (location (string-ascii 100)))
    (map-get? collection-points location)
)

(define-read-only (get-material-value (material-type (string-ascii 50)))
    (map-get? material-values material-type)
)

(define-read-only (get-recovery-opportunity (opportunity-id uint))
    (map-get? recovery-opportunities opportunity-id)
)

(define-read-only (get-participant-stats (participant principal))
    (map-get? participant-stats participant)
)

(define-read-only (get-total-waste-tracked)
    (var-get total-waste-tracked)
)

(define-read-only (get-total-streams)
    (- (var-get next-stream-id) u1)
)
