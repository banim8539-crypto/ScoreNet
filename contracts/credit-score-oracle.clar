;; title: credit-score-oracle
;; version: 1.0.0
;; summary: ScoreNet - Decentralized Credit Score Oracle System
;; description: A proof-based identity-driven credit scoring system that allows users to build and maintain their credit reputation on the Stacks blockchain

;; Error constants
(define-constant ERR-USER-NOT-FOUND (err u404))
(define-constant ERR-USER-ALREADY-EXISTS (err u409))
(define-constant ERR-UNAUTHORIZED (err u401))
(define-constant ERR-INVALID-AMOUNT (err u400))
(define-constant ERR-INVALID-SCORE (err u422))
(define-constant ERR-PAYMENT-NOT-FOUND (err u404))
(define-constant ERR-INVALID-PAYMENT-STATUS (err u400))
(define-constant ERR-CREDIT-LIMIT-EXCEEDED (err u403))
(define-constant ERR-INSUFFICIENT-BALANCE (err u402))

;; System constants
(define-constant MIN-CREDIT-SCORE u300)
(define-constant MAX-CREDIT-SCORE u850)
(define-constant DEFAULT-CREDIT-SCORE u600)
(define-constant DEFAULT-CREDIT-LIMIT u1000)
(define-constant MAX-PAYMENT-HISTORY u100)
(define-constant PAYMENT-ON-TIME "on-time")
(define-constant PAYMENT-LATE "late")
(define-constant PAYMENT-MISSED "missed")
(define-constant CONTRACT-OWNER tx-sender)

;; Data variables
(define-data-var next-payment-id uint u1)
(define-data-var total-users uint u0)
(define-data-var oracle-fee uint u100)
(define-data-var system-active bool true)

;; User profile data structure
(define-map user-profiles
  { user: principal }
  {
    credit-score: uint,
    credit-limit: uint,
    current-balance: uint,
    total-payments: uint,
    on-time-payments: uint,
    late-payments: uint,
    missed-payments: uint,
    account-age: uint,
    last-payment-block: uint,
    is-verified: bool,
    registration-block: uint,
    utilization-ratio: uint
  }
)

;; Payment history tracking
(define-map payment-history
  { payment-id: uint }
  {
    user: principal,
    amount: uint,
    status: (string-ascii 10),
    block-height: uint,
    account-balance-before: uint,
    account-balance-after: uint,
    credit-score-impact: int
  }
)

;; User payment IDs for history lookup
(define-map user-payment-ids
  { user: principal }
  { payment-ids: (list 100 uint) }
)

;; Credit utilization tracking
(define-map credit-accounts
  { user: principal, account-id: uint }
  {
    account-type: (string-ascii 20),
    credit-limit: uint,
    current-balance: uint,
    interest-rate: uint,
    status: (string-ascii 10),
    created-block: uint
  }
)

;; Oracle access permissions
(define-map oracle-permissions
  { requester: principal }
  { is-authorized: bool, fee-paid: uint }
)

;; System administrators
(define-map system-admins
  { admin: principal }
  { is-active: bool }
)

;; User registration and profile management
(define-public (register-user)
  (let (
    (user tx-sender)
    (current-block stacks-block-height)
  )
    (asserts! (var-get system-active) ERR-UNAUTHORIZED)
    (asserts! (is-none (map-get? user-profiles { user: user })) ERR-USER-ALREADY-EXISTS)
    
    (map-set user-profiles
      { user: user }
      {
        credit-score: DEFAULT-CREDIT-SCORE,
        credit-limit: DEFAULT-CREDIT-LIMIT,
        current-balance: u0,
        total-payments: u0,
        on-time-payments: u0,
        late-payments: u0,
        missed-payments: u0,
        account-age: u0,
        last-payment-block: u0,
        is-verified: false,
        registration-block: current-block,
        utilization-ratio: u0
      }
    )
    
    (map-set user-payment-ids
      { user: user }
      { payment-ids: (list) }
    )
    
    (var-set total-users (+ (var-get total-users) u1))
    (ok true)
  )
)

;; Record a payment and update credit score
(define-public (record-payment (amount uint) (status (string-ascii 10)))
  (let (
    (user tx-sender)
    (payment-id (var-get next-payment-id))
    (current-block stacks-block-height)
    (user-profile (unwrap! (map-get? user-profiles { user: user }) ERR-USER-NOT-FOUND))
    (balance-before (get current-balance user-profile))
    (balance-after (if (is-eq status PAYMENT-ON-TIME) 
                      (if (>= balance-before amount) (- balance-before amount) u0)
                      balance-before))
  )
    (asserts! (var-get system-active) ERR-UNAUTHORIZED)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (or (is-eq status PAYMENT-ON-TIME) 
                  (is-eq status PAYMENT-LATE) 
                  (is-eq status PAYMENT-MISSED)) ERR-INVALID-PAYMENT-STATUS)
    
    ;; Record payment history
    (map-set payment-history
      { payment-id: payment-id }
      {
        user: user,
        amount: amount,
        status: status,
        block-height: current-block,
        account-balance-before: balance-before,
        account-balance-after: balance-after,
        credit-score-impact: (calculate-score-impact status amount)
      }
    )
    
    ;; Update user payment IDs
    (let (
      (current-payment-ids (default-to (list) (get payment-ids (map-get? user-payment-ids { user: user }))))
      (updated-payment-ids (unwrap-panic (as-max-len? (append current-payment-ids payment-id) u100)))
    )
      (map-set user-payment-ids
        { user: user }
        { payment-ids: updated-payment-ids }
      )
    )
    
    ;; Update user profile
    (update-user-profile-after-payment user status amount balance-after)
    
    (var-set next-payment-id (+ payment-id u1))
    (ok payment-id)
  )
)

;; Update credit limit
(define-public (update-credit-limit (new-limit uint))
  (let (
    (user tx-sender)
    (user-profile (unwrap! (map-get? user-profiles { user: user }) ERR-USER-NOT-FOUND))
  )
    (asserts! (var-get system-active) ERR-UNAUTHORIZED)
    (asserts! (> new-limit u0) ERR-INVALID-AMOUNT)
    
    (map-set user-profiles
      { user: user }
      (merge user-profile { credit-limit: new-limit })
    )
    
    (ok true)
  )
)

;; Add balance to account
(define-public (add-balance (amount uint))
  (let (
    (user tx-sender)
    (user-profile (unwrap! (map-get? user-profiles { user: user }) ERR-USER-NOT-FOUND))
    (current-balance (get current-balance user-profile))
    (credit-limit (get credit-limit user-profile))
    (new-balance (+ current-balance amount))
  )
    (asserts! (var-get system-active) ERR-UNAUTHORIZED)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (<= new-balance credit-limit) ERR-CREDIT-LIMIT-EXCEEDED)
    
    (map-set user-profiles
      { user: user }
      (merge user-profile 
        { 
          current-balance: new-balance,
          utilization-ratio: (/ (* new-balance u100) credit-limit)
        }
      )
    )
    
    (ok new-balance)
  )
)

;; Verify user identity (admin only)
(define-public (verify-user (user-to-verify principal))
  (let (
    (user-profile (unwrap! (map-get? user-profiles { user: user-to-verify }) ERR-USER-NOT-FOUND))
  )
    (asserts! (is-system-admin tx-sender) ERR-UNAUTHORIZED)
    
    (map-set user-profiles
      { user: user-to-verify }
      (merge user-profile { is-verified: true })
    )
    
    (ok true)
  )
)

;; Grant oracle access
(define-public (grant-oracle-access (requester principal))
  (begin
    (asserts! (is-system-admin tx-sender) ERR-UNAUTHORIZED)
    
    (map-set oracle-permissions
      { requester: requester }
      { is-authorized: true, fee-paid: u0 }
    )
    
    (ok true)
  )
)

;; System admin functions
(define-public (add-system-admin (new-admin principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    
    (map-set system-admins
      { admin: new-admin }
      { is-active: true }
    )
    
    (ok true)
  )
)

;; Toggle system status
(define-public (toggle-system-status)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (var-set system-active (not (var-get system-active)))
    (ok (var-get system-active))
  )
)

;; Read-only functions

;; Get user credit score
(define-read-only (get-credit-score (user principal))
  (let (
    (user-profile (map-get? user-profiles { user: user }))
  )
    (match user-profile
      profile (ok (get credit-score profile))
      ERR-USER-NOT-FOUND
    )
  )
)

;; Get complete user profile
(define-read-only (get-user-profile (user principal))
  (let (
    (user-profile (map-get? user-profiles { user: user }))
  )
    (match user-profile
      profile (ok profile)
      ERR-USER-NOT-FOUND
    )
  )
)

;; Get user payment history
(define-read-only (get-user-payment-history (user principal))
  (let (
    (payment-ids-data (map-get? user-payment-ids { user: user }))
  )
    (match payment-ids-data
      ids-data (ok (get payment-ids ids-data))
      ERR-USER-NOT-FOUND
    )
  )
)

;; Get payment details
(define-read-only (get-payment-details (payment-id uint))
  (let (
    (payment-data (map-get? payment-history { payment-id: payment-id }))
  )
    (match payment-data
      payment (ok payment)
      ERR-PAYMENT-NOT-FOUND
    )
  )
)

;; Get system statistics
(define-read-only (get-system-stats)
  (ok {
    total-users: (var-get total-users),
    oracle-fee: (var-get oracle-fee),
    system-active: (var-get system-active),
    next-payment-id: (var-get next-payment-id)
  })
)

;; Check if user is verified
(define-read-only (is-user-verified (user principal))
  (let (
    (user-profile (map-get? user-profiles { user: user }))
  )
    (match user-profile
      profile (ok (get is-verified profile))
      ERR-USER-NOT-FOUND
    )
  )
)

;; Check oracle permissions
(define-read-only (has-oracle-access (requester principal))
  (let (
    (permissions (map-get? oracle-permissions { requester: requester }))
  )
    (match permissions
      perms (ok (get is-authorized perms))
      (ok false)
    )
  )
)

;; Private helper functions

;; Calculate credit score impact based on payment status
(define-private (calculate-score-impact (status (string-ascii 10)) (amount uint))
  (if (is-eq status PAYMENT-ON-TIME)
    (+ 1 (to-int (/ amount u1000)))  ;; Positive impact for on-time payments
    (if (is-eq status PAYMENT-LATE)
      (- 0 (to-int (/ amount u500)))  ;; Negative impact for late payments
      (- 0 (to-int (/ amount u200)))  ;; Higher negative impact for missed payments
    )
  )
)

;; Update user profile after payment
(define-private (update-user-profile-after-payment (user principal) (status (string-ascii 10)) (amount uint) (new-balance uint))
  (let (
    (user-profile (unwrap-panic (map-get? user-profiles { user: user })))
    (current-score (get credit-score user-profile))
    (score-impact (calculate-score-impact status amount))
    (new-score (calculate-new-credit-score current-score score-impact))
    (total-payments (+ (get total-payments user-profile) u1))
    (on-time-count (if (is-eq status PAYMENT-ON-TIME) (+ (get on-time-payments user-profile) u1) (get on-time-payments user-profile)))
    (late-count (if (is-eq status PAYMENT-LATE) (+ (get late-payments user-profile) u1) (get late-payments user-profile)))
    (missed-count (if (is-eq status PAYMENT-MISSED) (+ (get missed-payments user-profile) u1) (get missed-payments user-profile)))
    (account-age (- stacks-block-height (get registration-block user-profile)))
  )
    (map-set user-profiles
      { user: user }
      (merge user-profile
        {
          credit-score: new-score,
          current-balance: new-balance,
          total-payments: total-payments,
          on-time-payments: on-time-count,
          late-payments: late-count,
          missed-payments: missed-count,
          account-age: account-age,
          last-payment-block: stacks-block-height,
          utilization-ratio: (/ (* new-balance u100) (get credit-limit user-profile))
        }
      )
    )
  )
)

;; Calculate new credit score
(define-private (calculate-new-credit-score (current-score uint) (impact int))
  (let (
    (new-score-int (+ (to-int current-score) impact))
    (new-score (if (< new-score-int (to-int MIN-CREDIT-SCORE))
                  MIN-CREDIT-SCORE
                  (if (> new-score-int (to-int MAX-CREDIT-SCORE))
                    MAX-CREDIT-SCORE
                    (to-uint new-score-int))))
  )
    new-score
  )
)

;; Check if user is system admin
(define-private (is-system-admin (user principal))
  (or 
    (is-eq user CONTRACT-OWNER)
    (default-to false (get is-active (map-get? system-admins { admin: user })))
  )
)
