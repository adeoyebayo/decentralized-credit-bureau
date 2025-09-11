;; Privacy-Preserving Data Sharing Protocols Smart Contract
;; This contract enables secure sharing of credit information while maintaining user privacy

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_USER_NOT_FOUND (err u201))
(define-constant ERR_INVALID_REQUEST (err u202))
(define-constant ERR_EXPIRED_CONSENT (err u203))
(define-constant ERR_INSUFFICIENT_PERMISSION (err u204))
(define-constant ERR_ALREADY_SHARED (err u205))

;; Data Variables
(define-data-var contract-admin principal CONTRACT_OWNER)
(define-data-var total-consents uint u0)
(define-data-var sharing-enabled bool true)
(define-data-var encryption-version uint u1)

;; Data Maps
(define-map user-consents
  principal
  {
    global-sharing: bool,
    selective-sharing: bool,
    consent-expiry: uint,
    consent-hash: (buff 32),
    revocation-count: uint
  }
)

(define-map data-sharing-permissions
  {owner: principal, requester: principal}
  {
    data-types: (list 10 (string-ascii 20)),
    permission-level: (string-ascii 10),
    granted-at: uint,
    expires-at: uint,
    usage-limit: uint,
    used-count: uint,
    is-active: bool
  }
)

(define-map shared-data-records
  {owner: principal, requester: principal, request-id: uint}
  {
    data-hash: (buff 32),
    encryption-key-hash: (buff 32),
    shared-at: uint,
    data-types: (list 5 (string-ascii 20)),
    access-count: uint,
    is-encrypted: bool
  }
)

(define-map privacy-preferences
  principal
  {
    min-requester-reputation: uint,
    max-sharing-duration: uint,
    allowed-purposes: (list 5 (string-ascii 30)),
    anonymization-level: (string-ascii 10),
    audit-trail-required: bool
  }
)

(define-map requester-profiles
  principal
  {
    reputation-score: uint,
    total-requests: uint,
    successful-requests: uint,
    verified-identity: bool,
    organization-type: (string-ascii 20),
    compliance-level: (string-ascii 10)
  }
)

(define-map audit-logs
  {user: principal, request-id: uint}
  {
    requester: principal,
    action: (string-ascii 20),
    timestamp: uint,
    data-accessed: (string-ascii 50),
    purpose: (string-ascii 30),
    compliance-checked: bool
  }
)

;; Public Functions

;; Set user consent and privacy preferences
(define-public (set-privacy-consent
  (global-sharing bool)
  (selective-sharing bool)
  (consent-duration uint)
  (min-reputation uint)
  (anonymization-level (string-ascii 10)))
  (let (
    (caller tx-sender)
    (consent-hash (hash160 (concat 
      (unwrap-panic (to-consensus-buff? caller))
      (unwrap-panic (to-consensus-buff? block-height))
    )))
  )
    ;; Set user consent
    (map-set user-consents caller {
      global-sharing: global-sharing,
      selective-sharing: selective-sharing,
      consent-expiry: (+ block-height consent-duration),
      consent-hash: consent-hash,
      revocation-count: u0
    })
    
    ;; Set privacy preferences
    (map-set privacy-preferences caller {
      min-requester-reputation: min-reputation,
      max-sharing-duration: consent-duration,
      allowed-purposes: (list "LENDING" "INSURANCE" "VERIFICATION"),
      anonymization-level: anonymization-level,
      audit-trail-required: true
    })
    
    (var-set total-consents (+ (var-get total-consents) u1))
    (ok true)
  )
)

;; Request access to user's data
(define-public (request-data-access
  (data-owner principal)
  (data-types (list 10 (string-ascii 20)))
  (purpose (string-ascii 30))
  (duration uint)
  (usage-limit uint))
  (let (
    (requester tx-sender)
    (owner-consent (unwrap! (map-get? user-consents data-owner) ERR_USER_NOT_FOUND))
    (owner-preferences (unwrap! (map-get? privacy-preferences data-owner) ERR_USER_NOT_FOUND))
    (requester-profile (get-or-create-requester-profile requester))
  )
    ;; Validate request
    (asserts! (>= (get reputation-score requester-profile) 
                 (get min-requester-reputation owner-preferences)) ERR_INSUFFICIENT_PERMISSION)
    (asserts! (<= duration (get max-sharing-duration owner-preferences)) ERR_INVALID_REQUEST)
    (asserts! (< block-height (get consent-expiry owner-consent)) ERR_EXPIRED_CONSENT)
    (asserts! (is-valid-purpose purpose owner-preferences) ERR_INVALID_REQUEST)
    
    ;; Create permission record
    (map-set data-sharing-permissions {owner: data-owner, requester: requester} {
      data-types: data-types,
      permission-level: "PENDING",
      granted-at: block-height,
      expires-at: (+ block-height duration),
      usage-limit: usage-limit,
      used-count: u0,
      is-active: false
    })
    
    ;; Update requester stats
    (update-requester-stats requester)
    
    (ok true)
  )
)

;; Grant or deny data access request
(define-public (respond-to-access-request
  (requester principal)
  (approved bool)
  (permission-level (string-ascii 10)))
  (let (
    (owner tx-sender)
    (permission-key {owner: owner, requester: requester})
    (permission-record (unwrap! (map-get? data-sharing-permissions permission-key) ERR_INVALID_REQUEST))
  )
    ;; Update permission record
    (map-set data-sharing-permissions permission-key (merge permission-record {
      permission-level: (if approved permission-level "DENIED"),
      is-active: approved
    }))
    
    ;; Create audit log
    (create-audit-log owner requester 
      (if approved "ACCESS_GRANTED" "ACCESS_DENIED")
      "MANUAL_APPROVAL"
    )
    
    (ok approved)
  )
)

;; Share encrypted data with authorized requester
(define-public (share-encrypted-data
  (data-owner principal)
  (request-id uint)
  (data-hash (buff 32))
  (encryption-key-hash (buff 32))
  (data-types (list 5 (string-ascii 20))))
  (let (
    (requester tx-sender)
    (permission-key {owner: data-owner, requester: requester})
    (permission-record (unwrap! (map-get? data-sharing-permissions permission-key) ERR_UNAUTHORIZED))
    (shared-key {owner: data-owner, requester: requester, request-id: request-id})
  )
    ;; Validate permission
    (asserts! (get is-active permission-record) ERR_UNAUTHORIZED)
    (asserts! (< (get used-count permission-record) (get usage-limit permission-record)) ERR_INVALID_REQUEST)
    (asserts! (< block-height (get expires-at permission-record)) ERR_EXPIRED_CONSENT)
    
    ;; Store shared data record
    (map-set shared-data-records shared-key {
      data-hash: data-hash,
      encryption-key-hash: encryption-key-hash,
      shared-at: block-height,
      data-types: data-types,
      access-count: u0,
      is-encrypted: true
    })
    
    ;; Update usage count
    (update-permission-usage permission-key)
    
    ;; Create audit log
    (create-audit-log data-owner requester "DATA_SHARED" "ENCRYPTED_TRANSFER")
    
    (ok true)
  )
)

;; Access shared data (for authorized requesters)
(define-public (access-shared-data
  (data-owner principal)
  (request-id uint)
  (access-purpose (string-ascii 30)))
  (let (
    (requester tx-sender)
    (shared-key {owner: data-owner, requester: requester, request-id: request-id})
    (shared-record (unwrap! (map-get? shared-data-records shared-key) ERR_UNAUTHORIZED))
    (permission-key {owner: data-owner, requester: requester})
    (permission-record (unwrap! (map-get? data-sharing-permissions permission-key) ERR_UNAUTHORIZED))
  )
    ;; Validate access
    (asserts! (get is-active permission-record) ERR_UNAUTHORIZED)
    (asserts! (< block-height (get expires-at permission-record)) ERR_EXPIRED_CONSENT)
    
    ;; Update access count
    (map-set shared-data-records shared-key (merge shared-record {
      access-count: (+ (get access-count shared-record) u1)
    }))
    
    ;; Create audit log
    (create-audit-log data-owner requester "DATA_ACCESSED" access-purpose)
    
    (ok (get data-hash shared-record))
  )
)

;; Revoke data sharing permission
(define-public (revoke-data-sharing (requester principal))
  (let (
    (owner tx-sender)
    (permission-key {owner: owner, requester: requester})
    (permission-record (unwrap! (map-get? data-sharing-permissions permission-key) ERR_INVALID_REQUEST))
    (owner-consent (unwrap! (map-get? user-consents owner) ERR_USER_NOT_FOUND))
  )
    ;; Deactivate permission
    (map-set data-sharing-permissions permission-key (merge permission-record {
      is-active: false,
      permission-level: "REVOKED"
    }))
    
    ;; Update consent revocation count
    (map-set user-consents owner (merge owner-consent {
      revocation-count: (+ (get revocation-count owner-consent) u1)
    }))
    
    ;; Create audit log
    (create-audit-log owner requester "PERMISSION_REVOKED" "USER_REQUEST")
    
    (ok true)
  )
)

;; Update requester reputation based on compliance
(define-public (update-requester-reputation
  (requester principal)
  (reputation-change int)
  (compliance-score uint))
  (let (
    (caller tx-sender)
    (requester-profile (get-or-create-requester-profile requester))
  )
    (asserts! (is-eq caller (var-get contract-admin)) ERR_UNAUTHORIZED)
    
    (let (
      (new-reputation (if (> reputation-change 0)
        (+ (get reputation-score requester-profile) (to-uint reputation-change))
        (if (> (get reputation-score requester-profile) (to-uint (* reputation-change -1)))
          (- (get reputation-score requester-profile) (to-uint (* reputation-change -1)))
          u0
        )
      ))
    )
      (map-set requester-profiles requester (merge requester-profile {
        reputation-score: new-reputation,
        compliance-level: (determine-compliance-level compliance-score)
      }))
    )
    
    (ok true)
  )
)

;; Batch revoke multiple permissions
(define-public (batch-revoke-permissions 
  (requesters (list 10 principal)))
  (let (
    (owner tx-sender)
  )
    (fold process-revocation requesters (ok true))
  )
)

;; Private Functions

;; Check if purpose is valid for user
(define-private (is-valid-purpose 
  (purpose (string-ascii 30))
  (preferences {
    min-requester-reputation: uint,
    max-sharing-duration: uint,
    allowed-purposes: (list 5 (string-ascii 30)),
    anonymization-level: (string-ascii 10),
    audit-trail-required: bool
  }))
  (is-some (index-of (get allowed-purposes preferences) purpose))
)

;; Get or create requester profile
(define-private (get-or-create-requester-profile (requester principal))
  (default-to {
    reputation-score: u50,
    total-requests: u0,
    successful-requests: u0,
    verified-identity: false,
    organization-type: "UNKNOWN",
    compliance-level: "BASIC"
  } (map-get? requester-profiles requester))
)

;; Update requester statistics
(define-private (update-requester-stats (requester principal))
  (let (
    (profile (get-or-create-requester-profile requester))
  )
    (map-set requester-profiles requester (merge profile {
      total-requests: (+ (get total-requests profile) u1)
    }))
  )
)

;; Update permission usage count
(define-private (update-permission-usage 
  (permission-key {owner: principal, requester: principal}))
  (let (
    (permission-record (unwrap-panic (map-get? data-sharing-permissions permission-key)))
  )
    (map-set data-sharing-permissions permission-key (merge permission-record {
      used-count: (+ (get used-count permission-record) u1)
    }))
  )
)

;; Create audit log entry
(define-private (create-audit-log
  (user principal)
  (requester principal)
  (action (string-ascii 20))
  (purpose (string-ascii 30)))
  (let (
    (request-id (+ (var-get total-consents) block-height))
  )
    (map-set audit-logs {user: user, request-id: request-id} {
      requester: requester,
      action: action,
      timestamp: block-height,
      data-accessed: "CREDIT_INFO",
      purpose: purpose,
      compliance-checked: true
    })
  )
)

;; Determine compliance level based on score
(define-private (determine-compliance-level (score uint))
  (if (>= score u90)
    "EXCELLENT"
    (if (>= score u75)
      "GOOD"
      (if (>= score u60)
        "BASIC"
        "POOR"
      )
    )
  )
)

;; Process single revocation in batch
(define-private (process-revocation
  (requester principal)
  (previous-result (response bool uint)))
  (match previous-result
    success (revoke-data-sharing requester)
    error previous-result
  )
)

;; Read Only Functions

;; Get user consent status
(define-read-only (get-user-consent (user principal))
  (map-get? user-consents user)
)

;; Get data sharing permission
(define-read-only (get-sharing-permission 
  (owner principal)
  (requester principal))
  (map-get? data-sharing-permissions {owner: owner, requester: requester})
)

;; Get user privacy preferences
(define-read-only (get-privacy-preferences (user principal))
  (map-get? privacy-preferences user)
)

;; Get requester profile
(define-read-only (get-requester-profile (requester principal))
  (map-get? requester-profiles requester)
)

;; Get shared data record
(define-read-only (get-shared-data-record
  (owner principal)
  (requester principal)
  (request-id uint))
  (map-get? shared-data-records {owner: owner, requester: requester, request-id: request-id})
)

;; Get audit log
(define-read-only (get-audit-log 
  (user principal)
  (request-id uint))
  (map-get? audit-logs {user: user, request-id: request-id})
)

;; Check if sharing is enabled
(define-read-only (is-sharing-enabled)
  (var-get sharing-enabled)
)

;; Get total consents given
(define-read-only (get-total-consents)
  (var-get total-consents)
)

;; Get encryption version
(define-read-only (get-encryption-version)
  (var-get encryption-version)
)

;; Get contract version
(define-read-only (get-contract-version)
  "1.0.0"
)
