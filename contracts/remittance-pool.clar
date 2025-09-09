
;; remittance-pool
;; Manages pooled remittances for efficient cross-border transfers
;; Handles deposits, batched settlements, and recipient tracking

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u4001))
(define-constant ERR_INSUFFICIENT_BALANCE (err u4002))
(define-constant ERR_INVALID_AMOUNT (err u4003))
(define-constant ERR_RECIPIENT_NOT_FOUND (err u4004))
(define-constant ERR_SETTLEMENT_NOT_FOUND (err u4005))
(define-constant ERR_ALREADY_SETTLED (err u4006))
(define-constant ERR_INSUFFICIENT_POOL (err u4007))
(define-constant ERR_INVALID_CURRENCY (err u4008))

(define-constant MIN_DEPOSIT u100)      ;; 0.01 STX minimum
(define-constant MAX_DEPOSIT u1000000000) ;; 1000 STX maximum
(define-constant SETTLEMENT_FEE u100)   ;; 0.01 STX fee per settlement
(define-constant BATCH_SIZE u50)        ;; Maximum remittances per batch

;; data vars
(define-data-var pool-operator principal CONTRACT_OWNER)
(define-data-var total-pool-balance uint u0)
(define-data-var next-remittance-id uint u1)
(define-data-var next-batch-id uint u1)
(define-data-var total-fees-collected uint u0)

;; remittance structure
(define-map remittances
  { id: uint }
  {
    sender: principal,
    recipient: (string-ascii 64),
    amount: uint,
    currency: (string-ascii 8),
    destination-country: (string-ascii 32),
    status: uint,
    created-block: uint,
    settled-block: (optional uint),
    batch-id: (optional uint),
    fees-paid: uint,
    exchange-rate: uint,
    final-amount: uint
  }
)

;; user balances
(define-map user-balances
  { user: principal }
  { balance: uint }
)

;; settlement batches
(define-map settlement-batches
  { batch-id: uint }
  {
    total-amount: uint,
    remittance-count: uint,
    status: uint,
    created-block: uint,
    settled-block: (optional uint),
    destination-country: (string-ascii 32),
    currency: (string-ascii 8),
    operator: principal,
    remittance-ids: (list 50 uint)
  }
)

;; country-specific pools
(define-map country-pools
  { country: (string-ascii 32) }
  { 
    total-balance: uint,
    pending-remittances: uint,
    completed-settlements: uint,
    last-settlement-block: uint
  }
)

;; supported currencies
(define-map supported-currencies
  { currency: (string-ascii 8) }
  { active: bool }
)

;; status constants
(define-constant STATUS_PENDING u0)
(define-constant STATUS_BATCHED u1)
(define-constant STATUS_SETTLED u2)
(define-constant STATUS_FAILED u3)

;; private functions
(define-private (is-valid-amount (amount uint))
  (and (>= amount MIN_DEPOSIT) (<= amount MAX_DEPOSIT))
)

(define-private (is-currency-supported (currency (string-ascii 8)))
  (default-to false (get active (map-get? supported-currencies { currency: currency })))
)

(define-private (update-user-balance (user principal) (amount uint) (add bool))
  (let (
    (current-balance (default-to { balance: u0 } (map-get? user-balances { user: user })))
    (current-amt (get balance current-balance))
    (new-amount (if add (+ current-amt amount) (- current-amt amount)))
  )
  (map-set user-balances { user: user } { balance: new-amount })
  true
  )
)

(define-private (update-country-pool (country (string-ascii 32)) (amount uint) (add bool))
  (let (
    (pool-data (default-to
      { total-balance: u0, pending-remittances: u0, completed-settlements: u0, last-settlement-block: u0 }
      (map-get? country-pools { country: country })
    ))
    (current-balance (get total-balance pool-data))
    (new-balance (if add (+ current-balance amount) (- current-balance amount)))
    (pending-count (get pending-remittances pool-data))
    (new-pending (if add (+ pending-count u1) (- pending-count u1)))
  )
  (map-set country-pools
    { country: country }
    (merge pool-data {
      total-balance: new-balance,
      pending-remittances: new-pending
    })
  )
  true
  )
)

;; public functions
(define-public (deposit-for-remittance (amount uint))
  (begin
    (asserts! (is-valid-amount amount) ERR_INVALID_AMOUNT)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (update-user-balance tx-sender amount true)
    (var-set total-pool-balance (+ (var-get total-pool-balance) amount))
    (ok true)
  )
)

(define-public (create-remittance (recipient (string-ascii 64)) (amount uint) (currency (string-ascii 8)) (destination-country (string-ascii 32)))
  (let (
    (remittance-id (var-get next-remittance-id))
    (sender tx-sender)
    (user-balance (default-to { balance: u0 } (map-get? user-balances { user: sender })))
    (total-cost (+ amount SETTLEMENT_FEE))
  )
  (asserts! (is-valid-amount amount) ERR_INVALID_AMOUNT)
  (asserts! (is-currency-supported currency) ERR_INVALID_CURRENCY)
  (asserts! (>= (get balance user-balance) total-cost) ERR_INSUFFICIENT_BALANCE)
  
  (map-set remittances
    { id: remittance-id }
    {
      sender: sender,
      recipient: recipient,
      amount: amount,
      currency: currency,
      destination-country: destination-country,
      status: STATUS_PENDING,
      created-block: block-height,
      settled-block: none,
      batch-id: none,
      fees-paid: SETTLEMENT_FEE,
      exchange-rate: u10000,
      final-amount: amount
    }
  )
  
  (update-user-balance sender total-cost false)
  (update-country-pool destination-country amount true)
  (var-set next-remittance-id (+ remittance-id u1))
  (var-set total-fees-collected (+ (var-get total-fees-collected) SETTLEMENT_FEE))
  (ok remittance-id)
  )
)

(define-public (create-settlement-batch (country (string-ascii 32)) (currency (string-ascii 8)) (remittance-ids (list 50 uint)))
  (let (
    (batch-id (var-get next-batch-id))
    (operator tx-sender)
  )
  (asserts! (is-eq operator (var-get pool-operator)) ERR_UNAUTHORIZED)
  (asserts! (<= (len remittance-ids) BATCH_SIZE) ERR_INVALID_AMOUNT)
  
  (let (
    (total-amount (fold calculate-batch-total remittance-ids u0))
  )
  (map-set settlement-batches
    { batch-id: batch-id }
    {
      total-amount: total-amount,
      remittance-count: (len remittance-ids),
      status: STATUS_PENDING,
      created-block: block-height,
      settled-block: none,
      destination-country: country,
      currency: currency,
      operator: operator,
      remittance-ids: remittance-ids
    }
  )
  
  (fold mark-remittance-batched remittance-ids batch-id)
  (var-set next-batch-id (+ batch-id u1))
  (ok batch-id)
  )
  )
)

(define-private (calculate-batch-total (remittance-id uint) (acc uint))
  (let (
    (remittance (map-get? remittances { id: remittance-id }))
  )
  (match remittance
    r (+ acc (get amount r))
    acc
  )
  )
)

(define-private (mark-remittance-batched (remittance-id uint) (batch-id uint))
  (let (
    (remittance (map-get? remittances { id: remittance-id }))
  )
  (match remittance
    r (begin
      (map-set remittances
        { id: remittance-id }
        (merge r { status: STATUS_BATCHED, batch-id: (some batch-id) })
      )
      batch-id
    )
    batch-id
  )
  )
)

(define-public (settle-batch (batch-id uint))
  (let (
    (batch (unwrap! (map-get? settlement-batches { batch-id: batch-id }) ERR_SETTLEMENT_NOT_FOUND))
    (operator tx-sender)
  )
  (asserts! (is-eq operator (var-get pool-operator)) ERR_UNAUTHORIZED)
  (asserts! (is-eq (get status batch) STATUS_PENDING) ERR_ALREADY_SETTLED)
  
  (map-set settlement-batches
    { batch-id: batch-id }
    (merge batch { status: STATUS_SETTLED, settled-block: (some block-height) })
  )
  
  (fold mark-remittance-settled (get remittance-ids batch) true)
  
  (let (
    (country (get destination-country batch))
    (pool-data (unwrap-panic (map-get? country-pools { country: country })))
  )
  (map-set country-pools
    { country: country }
    (merge pool-data {
      completed-settlements: (+ (get completed-settlements pool-data) u1),
      last-settlement-block: block-height
    })
  )
  )
  
  (ok true)
  )
)

(define-private (mark-remittance-settled (remittance-id uint) (acc bool))
  (let (
    (remittance (map-get? remittances { id: remittance-id }))
  )
  (match remittance
    r (begin
      (map-set remittances
        { id: remittance-id }
        (merge r { status: STATUS_SETTLED, settled-block: (some block-height) })
      )
      true
    )
    acc
  )
  )
)

(define-public (add-supported-currency (currency (string-ascii 8)))
  (begin
    (asserts! (is-eq tx-sender (var-get pool-operator)) ERR_UNAUTHORIZED)
    (map-set supported-currencies { currency: currency } { active: true })
    (ok true)
  )
)

(define-public (withdraw-balance (amount uint))
  (let (
    (user tx-sender)
    (user-balance (default-to { balance: u0 } (map-get? user-balances { user: user })))
  )
  (asserts! (>= (get balance user-balance) amount) ERR_INSUFFICIENT_BALANCE)
  (try! (as-contract (stx-transfer? amount tx-sender user)))
  (update-user-balance user amount false)
  (var-set total-pool-balance (- (var-get total-pool-balance) amount))
  (ok true)
  )
)

;; read-only functions
(define-read-only (get-remittance (id uint))
  (map-get? remittances { id: id })
)

(define-read-only (get-user-balance (user principal))
  (default-to { balance: u0 } (map-get? user-balances { user: user }))
)

(define-read-only (get-settlement-batch (batch-id uint))
  (map-get? settlement-batches { batch-id: batch-id })
)

(define-read-only (get-country-pool (country (string-ascii 32)))
  (map-get? country-pools { country: country })
)

(define-read-only (get-pool-stats)
  {
    total-balance: (var-get total-pool-balance),
    next-remittance-id: (var-get next-remittance-id),
    next-batch-id: (var-get next-batch-id),
    total-fees-collected: (var-get total-fees-collected),
    pool-operator: (var-get pool-operator)
  }
)

(define-read-only (is-currency-active (currency (string-ascii 8)))
  (is-currency-supported currency)
)

