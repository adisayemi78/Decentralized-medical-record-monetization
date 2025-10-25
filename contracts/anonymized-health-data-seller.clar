;; Anonymized Health Data Seller
;; Manages patient consent, anonymizes health records, facilitates research access, tracks usage, distributes payments, and ensures compliance

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-status (err u103))
(define-constant err-no-consent (err u104))
(define-constant err-already-exists (err u105))
(define-constant err-insufficient-payment (err u106))
(define-constant err-invalid-amount (err u107))
(define-constant err-consent-revoked (err u108))

;; Consent status
(define-constant consent-active u1)
(define-constant consent-revoked u2)
(define-constant consent-expired u3)

;; Access status
(define-constant access-pending u1)
(define-constant access-granted u2)
(define-constant access-denied u3)
(define-constant access-expired u4)

;; Data Variables
(define-data-var consent-id-nonce uint u0)
(define-data-var access-request-id-nonce uint u0)
(define-data-var total-patients uint u0)
(define-data-var total-researchers uint u0)
(define-data-var total-revenue uint u0)
(define-data-var platform-fee-percentage uint u200) ;; 2%

;; Data Maps

;; Patient consent records
(define-map patient-consents
  { patient: principal, consent-id: uint }
  {
    data-types: (list 10 (string-ascii 50)),
    anonymization-level: uint,
    price-per-access: uint,
    status: uint,
    created-at: uint,
    expires-at: uint,
    total-accesses: uint,
    total-earned: uint
  }
)

;; Patient consent count
(define-map patient-consent-count
  { patient: principal }
  { count: uint }
)

;; Research access requests
(define-map access-requests
  { request-id: uint }
  {
    researcher: principal,
    patient: principal,
    consent-id: uint,
    purpose: (string-ascii 200),
    payment-amount: uint,
    status: uint,
    requested-at: uint,
    granted-at: uint,
    expires-at: uint
  }
)

;; Data usage tracking
(define-map usage-logs
  { request-id: uint, log-index: uint }
  {
    accessed-at: uint,
    access-type: (string-ascii 50),
    researcher: principal
  }
)

(define-map usage-log-counts
  { request-id: uint }
  { count: uint }
)

;; Payment records
(define-map payment-records
  { patient: principal, payment-index: uint }
  {
    amount: uint,
    from: principal,
    request-id: uint,
    paid-at: uint
  }
)

(define-map payment-counts
  { patient: principal }
  { count: uint }
)

;; Researcher reputation
(define-map researcher-profiles
  { researcher: principal }
  {
    total-requests: uint,
    approved-requests: uint,
    total-spent: uint,
    reputation-score: uint,
    registered-at: uint
  }
)

;; Patient statistics
(define-map patient-stats
  { patient: principal }
  {
    total-consents: uint,
    active-consents: uint,
    total-accesses: uint,
    total-earned: uint,
    joined-at: uint
  }
)

;; Private Functions

(define-private (get-next-consent-id)
  (let ((current-id (var-get consent-id-nonce)))
    (var-set consent-id-nonce (+ current-id u1))
    current-id
  )
)

(define-private (get-next-request-id)
  (let ((current-id (var-get access-request-id-nonce)))
    (var-set access-request-id-nonce (+ current-id u1))
    current-id
  )
)

(define-private (calculate-platform-fee (amount uint))
  (/ (* amount (var-get platform-fee-percentage)) u10000)
)

;; Public Functions

;; Create patient consent
(define-public (create-consent
  (data-types (list 10 (string-ascii 50)))
  (anonymization-level uint)
  (price-per-access uint)
  (duration-blocks uint)
)
  (let (
    (consent-id (get-next-consent-id))
    (patient-count (default-to { count: u0 } (map-get? patient-consent-count { patient: tx-sender })))
    (expires-at (+ stacks-block-height duration-blocks))
  )
    (asserts! (> price-per-access u0) err-invalid-amount)
    (asserts! (> duration-blocks u0) err-invalid-amount)
    (asserts! (<= anonymization-level u5) err-invalid-amount)
    
    ;; Create consent
    (map-set patient-consents
      { patient: tx-sender, consent-id: consent-id }
      {
        data-types: data-types,
        anonymization-level: anonymization-level,
        price-per-access: price-per-access,
        status: consent-active,
        created-at: stacks-block-height,
        expires-at: expires-at,
        total-accesses: u0,
        total-earned: u0
      }
    )
    
    ;; Update patient tracking
    (map-set patient-consent-count
      { patient: tx-sender }
      { count: (+ (get count patient-count) u1) }
    )
    
    ;; Initialize or update patient stats
    (let (
      (stats (default-to
        { total-consents: u0, active-consents: u0, total-accesses: u0, 
          total-earned: u0, joined-at: stacks-block-height }
        (map-get? patient-stats { patient: tx-sender })
      ))
    )
      (map-set patient-stats
        { patient: tx-sender }
        (merge stats {
          total-consents: (+ (get total-consents stats) u1),
          active-consents: (+ (get active-consents stats) u1)
        })
      )
    )
    
    (var-set total-patients (+ (var-get total-patients) u1))
    (ok consent-id)
  )
)

;; Request data access
(define-public (request-access
  (patient principal)
  (consent-id uint)
  (purpose (string-ascii 200))
  (duration-blocks uint)
)
  (let (
    (consent (unwrap! (map-get? patient-consents { patient: patient, consent-id: consent-id }) err-not-found))
    (request-id (get-next-request-id))
    (payment-amount (get price-per-access consent))
  )
    (asserts! (is-eq (get status consent) consent-active) err-consent-revoked)
    (asserts! (< stacks-block-height (get expires-at consent)) err-consent-revoked)
    (asserts! (> duration-blocks u0) err-invalid-amount)
    
    ;; Transfer payment to contract
    (try! (stx-transfer? payment-amount tx-sender (as-contract tx-sender)))
    
    ;; Create access request
    (map-set access-requests
      { request-id: request-id }
      {
        researcher: tx-sender,
        patient: patient,
        consent-id: consent-id,
        purpose: purpose,
        payment-amount: payment-amount,
        status: access-pending,
        requested-at: stacks-block-height,
        granted-at: u0,
        expires-at: (+ stacks-block-height duration-blocks)
      }
    )
    
    ;; Initialize usage log count
    (map-set usage-log-counts
      { request-id: request-id }
      { count: u0 }
    )
    
    ;; Update researcher profile
    (let (
      (profile (default-to
        { total-requests: u0, approved-requests: u0, total-spent: u0, 
          reputation-score: u100, registered-at: stacks-block-height }
        (map-get? researcher-profiles { researcher: tx-sender })
      ))
    )
      (map-set researcher-profiles
        { researcher: tx-sender }
        (merge profile {
          total-requests: (+ (get total-requests profile) u1),
          total-spent: (+ (get total-spent profile) payment-amount)
        })
      )
    )
    
    (ok request-id)
  )
)

;; Grant access (automatic approval for now)
(define-public (grant-access (request-id uint))
  (let (
    (request (unwrap! (map-get? access-requests { request-id: request-id }) err-not-found))
    (consent (unwrap! (map-get? patient-consents 
      { patient: (get patient request), consent-id: (get consent-id request) }) err-not-found))
    (platform-fee (calculate-platform-fee (get payment-amount request)))
    (patient-payment (- (get payment-amount request) platform-fee))
    (payment-count (default-to { count: u0 } (map-get? payment-counts { patient: (get patient request) })))
  )
    (asserts! (is-eq (get status request) access-pending) err-invalid-status)
    (asserts! (is-eq tx-sender (get patient request)) err-unauthorized)
    
    ;; Release payment to patient
    (try! (as-contract (stx-transfer? patient-payment tx-sender (get patient request))))
    
    ;; Update request status
    (map-set access-requests
      { request-id: request-id }
      (merge request {
        status: access-granted,
        granted-at: stacks-block-height
      })
    )
    
    ;; Update consent stats
    (map-set patient-consents
      { patient: (get patient request), consent-id: (get consent-id request) }
      (merge consent {
        total-accesses: (+ (get total-accesses consent) u1),
        total-earned: (+ (get total-earned consent) patient-payment)
      })
    )
    
    ;; Record payment
    (map-set payment-records
      { patient: (get patient request), payment-index: (get count payment-count) }
      {
        amount: patient-payment,
        from: (get researcher request),
        request-id: request-id,
        paid-at: stacks-block-height
      }
    )
    
    (map-set payment-counts
      { patient: (get patient request) }
      { count: (+ (get count payment-count) u1) }
    )
    
    ;; Update statistics
    (var-set total-revenue (+ (var-get total-revenue) (get payment-amount request)))
    
    (ok true)
  )
)

;; Log data usage
(define-public (log-usage (request-id uint) (access-type (string-ascii 50)))
  (let (
    (request (unwrap! (map-get? access-requests { request-id: request-id }) err-not-found))
    (log-count (unwrap! (map-get? usage-log-counts { request-id: request-id }) err-not-found))
  )
    (asserts! (is-eq (get status request) access-granted) err-unauthorized)
    (asserts! (is-eq tx-sender (get researcher request)) err-unauthorized)
    (asserts! (< stacks-block-height (get expires-at request)) err-invalid-status)
    
    ;; Log usage
    (map-set usage-logs
      { request-id: request-id, log-index: (get count log-count) }
      {
        accessed-at: stacks-block-height,
        access-type: access-type,
        researcher: tx-sender
      }
    )
    
    ;; Update count
    (map-set usage-log-counts
      { request-id: request-id }
      { count: (+ (get count log-count) u1) }
    )
    
    (ok true)
  )
)

;; Revoke consent
(define-public (revoke-consent (consent-id uint))
  (let (
    (consent (unwrap! (map-get? patient-consents { patient: tx-sender, consent-id: consent-id }) err-not-found))
  )
    (asserts! (is-eq (get status consent) consent-active) err-invalid-status)
    
    (map-set patient-consents
      { patient: tx-sender, consent-id: consent-id }
      (merge consent { status: consent-revoked })
    )
    
    (ok true)
  )
)

;; Deny access request
(define-public (deny-access (request-id uint))
  (let (
    (request (unwrap! (map-get? access-requests { request-id: request-id }) err-not-found))
    (payment-amount (get payment-amount request))
  )
    (asserts! (is-eq tx-sender (get patient request)) err-unauthorized)
    (asserts! (is-eq (get status request) access-pending) err-invalid-status)
    
    ;; Refund researcher
    (try! (as-contract (stx-transfer? payment-amount tx-sender (get researcher request))))
    
    ;; Update request
    (map-set access-requests
      { request-id: request-id }
      (merge request { status: access-denied })
    )
    
    (ok true)
  )
)

;; Admin: Set platform fee
(define-public (set-platform-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-fee u500) err-invalid-amount)
    (var-set platform-fee-percentage new-fee)
    (ok true)
  )
)

;; Read-only functions

(define-read-only (get-consent (patient principal) (consent-id uint))
  (map-get? patient-consents { patient: patient, consent-id: consent-id })
)

(define-read-only (get-patient-consent-count (patient principal))
  (default-to { count: u0 } (map-get? patient-consent-count { patient: patient }))
)

(define-read-only (get-access-request (request-id uint))
  (map-get? access-requests { request-id: request-id })
)

(define-read-only (get-usage-log (request-id uint) (log-index uint))
  (map-get? usage-logs { request-id: request-id, log-index: log-index })
)

(define-read-only (get-usage-log-count (request-id uint))
  (map-get? usage-log-counts { request-id: request-id })
)

(define-read-only (get-payment-record (patient principal) (payment-index uint))
  (map-get? payment-records { patient: patient, payment-index: payment-index })
)

(define-read-only (get-payment-count (patient principal))
  (default-to { count: u0 } (map-get? payment-counts { patient: patient }))
)

(define-read-only (get-researcher-profile (researcher principal))
  (map-get? researcher-profiles { researcher: researcher })
)

(define-read-only (get-patient-stats (patient principal))
  (map-get? patient-stats { patient: patient })
)

(define-read-only (get-platform-stats)
  {
    total-patients: (var-get total-patients),
    total-researchers: (var-get total-researchers),
    total-revenue: (var-get total-revenue),
    platform-fee: (var-get platform-fee-percentage)
  }
)

;; title: anonymized-health-data-seller
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

