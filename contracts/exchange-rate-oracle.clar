
;; exchange-rate-oracle
;; Provides exchange rate data for cross-border remittances
;; Maintains historical rate data with timestamping and validation

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u3001))
(define-constant ERR_INVALID_RATE (err u3002))
(define-constant ERR_RATE_NOT_FOUND (err u3003))
(define-constant ERR_INVALID_CURRENCY (err u3004))
(define-constant ERR_STALE_RATE (err u3005))
(define-constant ERR_DUPLICATE_RATE (err u3006))
(define-constant ERR_INVALID_TIMESTAMP (err u3007))

(define-constant MIN_RATE u1)           ;; 0.0001 minimum rate
(define-constant MAX_RATE u100000000)   ;; 10,000 maximum rate
(define-constant MAX_RATE_AGE u144)     ;; 144 blocks (~24 hours)
(define-constant RATE_PRECISION u10000) ;; 4 decimal places

;; data vars
(define-data-var oracle-admin principal CONTRACT_OWNER)
(define-data-var total-rates-updated uint u0)
(define-data-var last-update-block uint u0)

;; currency pair structure: "USD-EUR", "USD-GBP", etc.
(define-map exchange-rates
  { pair: (string-ascii 8) }
  {
    rate: uint,
    timestamp: uint,
    block-height: uint,
    source: (string-ascii 32),
    confidence: uint,
    volume-24h: uint,
    last-updated-by: principal
  }
)

;; historical rates (last 10 updates per pair)
(define-map rate-history
  { pair: (string-ascii 8) }
  {
    rates: (list 10 {
      rate: uint,
      timestamp: uint,
      block-height: uint
    })
  }
)

;; supported currency pairs
(define-map supported-pairs
  { pair: (string-ascii 8) }
  { active: bool }
)

;; rate provider permissions
(define-map rate-providers
  { provider: principal }
  { 
    authorized: bool,
    reputation: uint,
    total-updates: uint,
    last-update: uint
  }
)

;; private functions
(define-private (is-authorized-provider (provider principal))
  (default-to false
    (get authorized (map-get? rate-providers { provider: provider }))
  )
)

(define-private (is-valid-rate (rate uint))
  (and (>= rate MIN_RATE) (<= rate MAX_RATE))
)

(define-private (is-rate-fresh (block-num uint))
  (<= (- block-height block-num) MAX_RATE_AGE)
)

(define-private (update-provider-stats (provider principal))
  (let (
    (provider-data (default-to
      { authorized: false, reputation: u0, total-updates: u0, last-update: u0 }
      (map-get? rate-providers { provider: provider })
    ))
  )
  (map-set rate-providers
    { provider: provider }
    (merge provider-data {
      total-updates: (+ (get total-updates provider-data) u1),
      last-update: block-height
    })
  )
  true
  )
)

(define-private (add-to-history (pair (string-ascii 8)) (rate uint))
  (let (
    (history (default-to { rates: (list) }
      (map-get? rate-history { pair: pair })
    ))
    (current-rates (get rates history))
    (new-entry { rate: rate, timestamp: (unwrap-panic (get-block-info? time block-height)), block-height: block-height })
  )
  (map-set rate-history
    { pair: pair }
    { rates: (unwrap-panic (as-max-len? (append current-rates new-entry) u10)) }
  )
  true
  )
)

;; public functions
(define-public (add-rate-provider (provider principal))
  (begin
    (asserts! (is-eq tx-sender (var-get oracle-admin)) ERR_UNAUTHORIZED)
    (map-set rate-providers
      { provider: provider }
      { authorized: true, reputation: u100, total-updates: u0, last-update: u0 }
    )
    (ok true)
  )
)

(define-public (remove-rate-provider (provider principal))
  (begin
    (asserts! (is-eq tx-sender (var-get oracle-admin)) ERR_UNAUTHORIZED)
    (map-delete rate-providers { provider: provider })
    (ok true)
  )
)

(define-public (add-currency-pair (pair (string-ascii 8)))
  (begin
    (asserts! (is-eq tx-sender (var-get oracle-admin)) ERR_UNAUTHORIZED)
    (asserts! (> (len pair) u0) ERR_INVALID_CURRENCY)
    (map-set supported-pairs { pair: pair } { active: true })
    (ok true)
  )
)

(define-public (update-rate (pair (string-ascii 8)) (rate uint) (source (string-ascii 32)) (confidence uint))
  (let (
    (provider tx-sender)
    (pair-active (default-to false (get active (map-get? supported-pairs { pair: pair }))))
  )
  (asserts! pair-active ERR_INVALID_CURRENCY)
  (asserts! (or (is-eq provider (var-get oracle-admin)) (is-authorized-provider provider)) ERR_UNAUTHORIZED)
  (asserts! (is-valid-rate rate) ERR_INVALID_RATE)
  (asserts! (and (>= confidence u0) (<= confidence u100)) ERR_INVALID_RATE)
  
  (map-set exchange-rates
    { pair: pair }
    {
      rate: rate,
      timestamp: (unwrap-panic (get-block-info? time block-height)),
      block-height: block-height,
      source: source,
      confidence: confidence,
      volume-24h: u0,
      last-updated-by: provider
    }
  )
  
  (add-to-history pair rate)
  (update-provider-stats provider)
  (var-set total-rates-updated (+ (var-get total-rates-updated) u1))
  (var-set last-update-block block-height)
  (ok true)
  )
)

(define-public (batch-update-rates (updates (list 10 { pair: (string-ascii 8), rate: uint, confidence: uint })))
  (let (
    (provider tx-sender)
  )
  (asserts! (or (is-eq provider (var-get oracle-admin)) (is-authorized-provider provider)) ERR_UNAUTHORIZED)
  
  (fold update-single-rate updates (ok true))
  )
)

(define-private (update-single-rate (update { pair: (string-ascii 8), rate: uint, confidence: uint }) (prev-result (response bool uint)))
  (match prev-result
    success-val (update-rate (get pair update) (get rate update) "batch-update" (get confidence update))
    error-val (err error-val)
  )
)

(define-public (emergency-update-rate (pair (string-ascii 8)) (rate uint))
  (begin
    (asserts! (is-eq tx-sender (var-get oracle-admin)) ERR_UNAUTHORIZED)
    (asserts! (is-valid-rate rate) ERR_INVALID_RATE)
    
    (map-set exchange-rates
      { pair: pair }
      {
        rate: rate,
        timestamp: (unwrap-panic (get-block-info? time block-height)),
        block-height: block-height,
        source: "emergency-update",
        confidence: u100,
        volume-24h: u0,
        last-updated-by: tx-sender
      }
    )
    
    (add-to-history pair rate)
    (var-set last-update-block block-height)
    (ok true)
  )
)

;; read-only functions
(define-read-only (get-rate (pair (string-ascii 8)))
  (map-get? exchange-rates { pair: pair })
)

(define-read-only (get-fresh-rate (pair (string-ascii 8)))
  (let (
    (rate-data (map-get? exchange-rates { pair: pair }))
  )
  (match rate-data
    rate (if (is-rate-fresh (get block-height rate))
      (some rate)
      none
    )
    none
  )
  )
)

(define-read-only (get-rate-history (pair (string-ascii 8)))
  (map-get? rate-history { pair: pair })
)

(define-read-only (get-supported-pairs)
  (ok (list "USD-EUR" "USD-GBP" "USD-JPY" "EUR-GBP" "BTC-USD"))
)

(define-read-only (get-provider-info (provider principal))
  (map-get? rate-providers { provider: provider })
)

(define-read-only (is-pair-supported (pair (string-ascii 8)))
  (default-to false (get active (map-get? supported-pairs { pair: pair })))
)

(define-read-only (get-oracle-stats)
  {
    total-rates-updated: (var-get total-rates-updated),
    last-update-block: (var-get last-update-block),
    oracle-admin: (var-get oracle-admin)
  }
)

(define-read-only (calculate-average-rate (pair (string-ascii 8)) (periods uint))
  (let (
    (history-data (map-get? rate-history { pair: pair }))
  )
  (match history-data
    history (let (
      (rates (get rates history))
      (rate-count (len rates))
      (take-count (if (< periods rate-count) periods rate-count))
    )
    (if (> take-count u0)
      (some (/ (fold + (map get-rate-from-entry rates) u0) take-count))
      none
    )
    )
    none
  )
  )
)

(define-private (get-rate-from-entry (entry { rate: uint, timestamp: uint, block-height: uint }))
  (get rate entry)
)

