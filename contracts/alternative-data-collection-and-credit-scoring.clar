;; Alternative Data Collection and Credit Scoring Smart Contract
;; This contract collects and analyzes non-traditional financial data to assess creditworthiness

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_USER_NOT_FOUND (err u101))
(define-constant ERR_INVALID_DATA (err u102))
(define-constant ERR_ALREADY_EXISTS (err u103))
(define-constant ERR_INSUFFICIENT_DATA (err u104))

;; Data Variables
(define-data-var contract-admin principal CONTRACT_OWNER)
(define-data-var total-users uint u0)
(define-data-var scoring-enabled bool true)

;; Data Maps
(define-map users 
  principal 
  {
    credit-score: uint,
    data-sources-count: uint,
    last-updated: uint,
    is-verified: bool,
    risk-level: (string-ascii 10)
  }
)

(define-map alternative-data
  {user: principal, data-type: (string-ascii 20)}
  {
    value: uint,
    timestamp: uint,
    source: (string-ascii 50),
    weight: uint,
    verified: bool
  }
)

(define-map data-sources
  (string-ascii 50)
  {
    is-authorized: bool,
    reliability-score: uint,
    data-count: uint
  }
)

(define-map credit-history
  principal
  (list 10 {
    score: uint,
    timestamp: uint,
    factors: (string-ascii 100)
  })
)

;; Public Functions

;; Register new user in the system
(define-public (register-user)
  (let (
    (caller tx-sender)
  )
    (asserts! (is-none (map-get? users caller)) ERR_ALREADY_EXISTS)
    (map-set users caller {
      credit-score: u0,
      data-sources-count: u0,
      last-updated: block-height,
      is-verified: false,
      risk-level: "UNKNOWN"
    })
    (var-set total-users (+ (var-get total-users) u1))
    (ok true)
  )
)

;; Submit alternative data from various sources
(define-public (submit-alternative-data 
  (data-type (string-ascii 20))
  (value uint)
  (source (string-ascii 50)))
  (let (
    (caller tx-sender)
    (current-time block-height)
    (data-key {user: caller, data-type: data-type})
  )
    (asserts! (is-some (map-get? users caller)) ERR_USER_NOT_FOUND)
    (asserts! (> value u0) ERR_INVALID_DATA)
    (asserts! (is-authorized-source source) ERR_UNAUTHORIZED)
    
    ;; Update data source statistics
    (update-data-source-stats source)
    
    ;; Store alternative data
    (map-set alternative-data data-key {
      value: value,
      timestamp: current-time,
      source: source,
      weight: (calculate-data-weight data-type source),
      verified: true
    })
    
    ;; Update user data count
    (update-user-data-count caller)
    
    (ok true)
  )
)

;; Calculate credit score based on alternative data
(define-public (calculate-credit-score (user principal))
  (let (
    (user-data (unwrap! (map-get? users user) ERR_USER_NOT_FOUND))
    (payment-score (get-data-score user "PAYMENT_HISTORY"))
    (utility-score (get-data-score user "UTILITY_BILLS"))
    (social-score (get-data-score user "SOCIAL_ACTIVITY"))
    (employment-score (get-data-score user "EMPLOYMENT"))
    (bank-score (get-data-score user "BANK_ACTIVITY"))
  )
    (asserts! (>= (get data-sources-count user-data) u3) ERR_INSUFFICIENT_DATA)
    
    ;; Weighted scoring algorithm
    (let (
      (total-score (+ 
        (* payment-score u35)     ;; 35% weight
        (* utility-score u20)     ;; 20% weight  
        (* social-score u15)      ;; 15% weight
        (* employment-score u20)  ;; 20% weight
        (* bank-score u10)        ;; 10% weight
      ))
      (final-score (/ total-score u100))
      (risk-level (determine-risk-level final-score))
    )
      ;; Update user credit score
      (map-set users user (merge user-data {
        credit-score: final-score,
        last-updated: block-height,
        is-verified: true,
        risk-level: risk-level
      }))
      
      ;; Add to credit history
      (add-to-credit-history user final-score)
      
      (ok final-score)
    )
  )
)

;; Get user's credit information
(define-public (get-credit-info (user principal))
  (let (
    (user-data (unwrap! (map-get? users user) ERR_USER_NOT_FOUND))
  )
    (asserts! (or 
      (is-eq tx-sender user)
      (is-eq tx-sender (var-get contract-admin))
    ) ERR_UNAUTHORIZED)
    
    (ok user-data)
  )
)

;; Update data from external oracles
(define-public (update-oracle-data 
  (user principal)
  (data-type (string-ascii 20))
  (value uint))
  (let (
    (caller tx-sender)
  )
    (asserts! (is-authorized-oracle caller) ERR_UNAUTHORIZED)
    (asserts! (is-some (map-get? users user)) ERR_USER_NOT_FOUND)
    
    (submit-alternative-data data-type value "ORACLE")
  )
)

;; Authorize new data source
(define-public (authorize-data-source 
  (source (string-ascii 50))
  (reliability uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR_UNAUTHORIZED)
    (asserts! (<= reliability u100) ERR_INVALID_DATA)
    
    (map-set data-sources source {
      is-authorized: true,
      reliability-score: reliability,
      data-count: u0
    })
    (ok true)
  )
)

;; Batch update multiple data points
(define-public (batch-update-data 
  (data-list (list 5 {
    data-type: (string-ascii 20),
    value: uint,
    source: (string-ascii 50)
  })))
  (let (
    (caller tx-sender)
  )
    (asserts! (is-some (map-get? users caller)) ERR_USER_NOT_FOUND)
    (fold batch-process-data data-list (ok true))
  )
)

;; Request credit score recalculation
(define-public (recalculate-score)
  (let (
    (caller tx-sender)
  )
    (calculate-credit-score caller)
  )
)

;; Private Functions

;; Check if data source is authorized
(define-private (is-authorized-source (source (string-ascii 50)))
  (match (map-get? data-sources source)
    source-data (get is-authorized source-data)
    false
  )
)

;; Check if caller is authorized oracle
(define-private (is-authorized-oracle (oracle principal))
  ;; For simplicity, admin can act as oracle
  (is-eq oracle (var-get contract-admin))
)

;; Calculate weight for data type and source
(define-private (calculate-data-weight 
  (data-type (string-ascii 20))
  (source (string-ascii 50)))
  (let (
    (source-data (default-to 
      {is-authorized: false, reliability-score: u0, data-count: u0}
      (map-get? data-sources source)
    ))
    (base-weight (if (is-eq data-type "PAYMENT_HISTORY") u40
      (if (is-eq data-type "UTILITY_BILLS") u25
        (if (is-eq data-type "EMPLOYMENT") u25
          (if (is-eq data-type "BANK_ACTIVITY") u20
            u10
          )
        )
      )
    ))
  )
    (/ (* base-weight (get reliability-score source-data)) u100)
  )
)

;; Get data score for specific type
(define-private (get-data-score 
  (user principal)
  (data-type (string-ascii 20)))
  (match (map-get? alternative-data {user: user, data-type: data-type})
    data-entry (/ (get value data-entry) u10) ;; Normalize score
    u0 ;; Default if no data
  )
)

;; Determine risk level based on score
(define-private (determine-risk-level (score uint))
  (if (>= score u750)
    "LOW"
    (if (>= score u650)
      "MEDIUM"
      (if (>= score u550)
        "HIGH"
        "VERY_HIGH"
      )
    )
  )
)

;; Update user data count
(define-private (update-user-data-count (user principal))
  (let (
    (user-data (unwrap-panic (map-get? users user)))
  )
    (map-set users user (merge user-data {
      data-sources-count: (+ (get data-sources-count user-data) u1)
    }))
  )
)

;; Update data source statistics
(define-private (update-data-source-stats (source (string-ascii 50)))
  (let (
    (source-data (unwrap-panic (map-get? data-sources source)))
  )
    (map-set data-sources source (merge source-data {
      data-count: (+ (get data-count source-data) u1)
    }))
  )
)

;; Add score to credit history
(define-private (add-to-credit-history (user principal) (score uint))
  (let (
    (current-history (default-to (list) (map-get? credit-history user)))
    (new-entry {
      score: score,
      timestamp: block-height,
      factors: "ALT_DATA_SCORING"
    })
  )
    (map-set credit-history user 
      (unwrap-panic (as-max-len? (append current-history new-entry) u10)))
  )
)

;; Process batch data update
(define-private (batch-process-data 
  (data-item {
    data-type: (string-ascii 20),
    value: uint,
    source: (string-ascii 50)
  })
  (previous-result (response bool uint)))
  (match previous-result
    success (submit-alternative-data 
      (get data-type data-item)
      (get value data-item)
      (get source data-item)
    )
    error previous-result
  )
)

;; Read Only Functions

;; Get total registered users
(define-read-only (get-total-users)
  (var-get total-users)
)

;; Get user's alternative data
(define-read-only (get-user-alternative-data 
  (user principal)
  (data-type (string-ascii 20)))
  (map-get? alternative-data {user: user, data-type: data-type})
)

;; Get data source information
(define-read-only (get-data-source-info (source (string-ascii 50)))
  (map-get? data-sources source)
)

;; Get user credit history
(define-read-only (get-credit-history (user principal))
  (map-get? credit-history user)
)

;; Check if scoring is enabled
(define-read-only (is-scoring-enabled)
  (var-get scoring-enabled)
)

;; Get contract version
(define-read-only (get-contract-version)
  "1.0.0"
)
