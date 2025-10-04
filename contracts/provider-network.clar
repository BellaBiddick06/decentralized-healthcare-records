;; Provider Network Contract
;; Coordinates healthcare provider access to patient records with proper authorization
;; Maintains professional credentials, processes insurance claims, and handles emergency protocols

;; Error constants
(define-constant ERR-UNAUTHORIZED (err u401))
(define-constant ERR-NOT-FOUND (err u404))
(define-constant ERR-ALREADY-EXISTS (err u409))
(define-constant ERR-INVALID-INPUT (err u400))
(define-constant ERR-EXPIRED (err u410))
(define-constant ERR-PERMISSION-DENIED (err u403))
(define-constant ERR-INSUFFICIENT-FUNDS (err u402))
(define-constant ERR-CLAIM-PROCESSING (err u500))

;; Provider status constants
(define-constant STATUS-PENDING u1)
(define-constant STATUS-VERIFIED u2)
(define-constant STATUS-SUSPENDED u3)
(define-constant STATUS-REVOKED u4)

;; Insurance claim status constants
(define-constant CLAIM-SUBMITTED u1)
(define-constant CLAIM-PROCESSING u2)
(define-constant CLAIM-APPROVED u3)
(define-constant CLAIM-DENIED u4)
(define-constant CLAIM-PAID u5)

;; Emergency access levels
(define-constant EMERGENCY-LEVEL-LOW u1)
(define-constant EMERGENCY-LEVEL-MEDIUM u2)
(define-constant EMERGENCY-LEVEL-HIGH u3)
(define-constant EMERGENCY-LEVEL-CRITICAL u4)

;; Data variables
(define-data-var contract-owner principal tx-sender)
(define-data-var network-admin principal tx-sender)
(define-data-var provider-counter uint u0)
(define-data-var claim-counter uint u0)
(define-data-var emergency-counter uint u0)

;; Healthcare provider registry
(define-map healthcare-providers
  { provider: principal }
  {
    name: (string-ascii 100),
    license-number: (string-ascii 50),
    license-type: (string-ascii 50),
    specialization: (string-ascii 100),
    institution: (string-ascii 100),
    verified-at: uint,
    expires-at: uint,
    status: uint,
    verified-by: principal,
    contact-info: (string-ascii 200)
  }
)

;; Provider credentials and certifications
(define-map provider-credentials
  { provider: principal, credential-type: (string-ascii 50) }
  {
    credential-name: (string-ascii 100),
    issuing-authority: (string-ascii 100),
    issued-date: uint,
    expiry-date: uint,
    credential-id: (string-ascii 100),
    verification-status: uint,
    verified-by: principal
  }
)

;; Patient-provider access requests
(define-map access-requests
  { request-id: uint }
  {
    patient: principal,
    provider: principal,
    requested-access: uint,
    record-types: (list 10 (string-ascii 50)),
    request-reason: (string-ascii 200),
    requested-at: uint,
    expires-at: uint,
    status: uint,
    processed-by: (optional principal),
    processed-at: (optional uint)
  }
)

;; Insurance claims processing
(define-map insurance-claims
  { claim-id: uint }
  {
    patient: principal,
    provider: principal,
    insurance-company: principal,
    service-date: uint,
    service-codes: (list 10 (string-ascii 20)),
    diagnosis-codes: (list 5 (string-ascii 20)),
    billed-amount: uint,
    approved-amount: uint,
    claim-status: uint,
    submitted-at: uint,
    processed-at: (optional uint),
    payment-date: (optional uint),
    denial-reason: (optional (string-ascii 200))
  }
)

;; Emergency access protocols
(define-map emergency-protocols
  { emergency-id: uint }
  {
    patient: principal,
    emergency-contact: principal,
    emergency-level: uint,
    accessing-provider: principal,
    access-reason: (string-ascii 200),
    initiated-at: uint,
    expires-at: uint,
    is-active: bool,
    authorized-by: (optional principal)
  }
)

;; Insurance company registry
(define-map insurance-companies
  { company: principal }
  {
    name: (string-ascii 100),
    license-number: (string-ascii 50),
    coverage-types: (list 20 (string-ascii 50)),
    authorized-at: uint,
    is-active: bool,
    contact-info: (string-ascii 200)
  }
)

;; Billing and payment records
(define-map billing-records
  { billing-id: uint }
  {
    provider: principal,
    patient: principal,
    service-date: uint,
    services: (list 10 (string-ascii 100)),
    total-amount: uint,
    insurance-covered: uint,
    patient-responsibility: uint,
    payment-status: uint,
    billing-date: uint,
    payment-due-date: uint
  }
)

;; Register healthcare provider with credentials
(define-public (register-provider 
  (name (string-ascii 100))
  (license-number (string-ascii 50))
  (license-type (string-ascii 50))
  (specialization (string-ascii 100))
  (institution (string-ascii 100))
  (contact-info (string-ascii 200))
)
  (let (
    (provider tx-sender)
    (current-time (unwrap! (get-stacks-block-info? time (- stacks-block-height u1)) ERR-INVALID-INPUT))
    (provider-id (+ (var-get provider-counter) u1))
  )
    (asserts! (is-none (map-get? healthcare-providers { provider: provider })) ERR-ALREADY-EXISTS)
    (asserts! (> (len name) u0) ERR-INVALID-INPUT)
    (asserts! (> (len license-number) u0) ERR-INVALID-INPUT)
    
    (var-set provider-counter provider-id)
    (ok (map-set healthcare-providers
      { provider: provider }
      {
        name: name,
        license-number: license-number,
        license-type: license-type,
        specialization: specialization,
        institution: institution,
        verified-at: u0,
        expires-at: (+ current-time u31536000), ;; 1 year
        status: STATUS-PENDING,
        verified-by: (var-get contract-owner),
        contact-info: contact-info
      }
    ))
  )
)

;; Verify provider credentials (admin only)
(define-public (verify-provider (provider principal))
  (let (
    (current-time (unwrap! (get-stacks-block-info? time (- stacks-block-height u1)) ERR-INVALID-INPUT))
    (provider-info (unwrap! (map-get? healthcare-providers { provider: provider }) ERR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (var-get network-admin)) ERR-UNAUTHORIZED)
    (asserts! (is-eq (get status provider-info) STATUS-PENDING) ERR-INVALID-INPUT)
    
    (ok (map-set healthcare-providers
      { provider: provider }
      (merge provider-info {
        verified-at: current-time,
        status: STATUS-VERIFIED,
        verified-by: tx-sender
      })
    ))
  )
)

;; Request access to patient records
(define-public (request-patient-access 
  (patient principal)
  (requested-access uint)
  (record-types (list 10 (string-ascii 50)))
  (request-reason (string-ascii 200))
  (duration uint)
)
  (let (
    (request-id (+ (var-get provider-counter) u1))
    (current-time (unwrap! (get-stacks-block-info? time (- stacks-block-height u1)) ERR-INVALID-INPUT))
    (provider-info (unwrap! (map-get? healthcare-providers { provider: tx-sender }) ERR-NOT-FOUND))
  )
    (asserts! (is-eq (get status provider-info) STATUS-VERIFIED) ERR-PERMISSION-DENIED)
    (asserts! (> duration u0) ERR-INVALID-INPUT)
    (asserts! (> (len request-reason) u0) ERR-INVALID-INPUT)
    
    (var-set provider-counter request-id)
    (ok (map-set access-requests
      { request-id: request-id }
      {
        patient: patient,
        provider: tx-sender,
        requested-access: requested-access,
        record-types: record-types,
        request-reason: request-reason,
        requested-at: current-time,
        expires-at: (+ current-time duration),
        status: STATUS-PENDING,
        processed-by: none,
        processed-at: none
      }
    ))
  )
)

;; Submit insurance claim
(define-public (submit-insurance-claim
  (patient principal)
  (insurance-company principal)
  (service-date uint)
  (service-codes (list 10 (string-ascii 20)))
  (diagnosis-codes (list 5 (string-ascii 20)))
  (billed-amount uint)
)
  (let (
    (claim-id (+ (var-get claim-counter) u1))
    (current-time (unwrap! (get-stacks-block-info? time (- stacks-block-height u1)) ERR-INVALID-INPUT))
    (provider-info (unwrap! (map-get? healthcare-providers { provider: tx-sender }) ERR-NOT-FOUND))
    (insurance-info (unwrap! (map-get? insurance-companies { company: insurance-company }) ERR-NOT-FOUND))
  )
    (asserts! (is-eq (get status provider-info) STATUS-VERIFIED) ERR-PERMISSION-DENIED)
    (asserts! (get is-active insurance-info) ERR-PERMISSION-DENIED)
    (asserts! (> billed-amount u0) ERR-INVALID-INPUT)
    (asserts! (> service-date u0) ERR-INVALID-INPUT)
    
    (var-set claim-counter claim-id)
    (ok (map-set insurance-claims
      { claim-id: claim-id }
      {
        patient: patient,
        provider: tx-sender,
        insurance-company: insurance-company,
        service-date: service-date,
        service-codes: service-codes,
        diagnosis-codes: diagnosis-codes,
        billed-amount: billed-amount,
        approved-amount: u0,
        claim-status: CLAIM-SUBMITTED,
        submitted-at: current-time,
        processed-at: none,
        payment-date: none,
        denial-reason: none
      }
    ))
  )
)

;; Initiate emergency access protocol
(define-public (initiate-emergency-access
  (patient principal)
  (emergency-level uint)
  (access-reason (string-ascii 200))
)
  (let (
    (emergency-id (+ (var-get emergency-counter) u1))
    (current-time (unwrap! (get-stacks-block-info? time (- stacks-block-height u1)) ERR-INVALID-INPUT))
    (provider-info (unwrap! (map-get? healthcare-providers { provider: tx-sender }) ERR-NOT-FOUND))
  )
    (asserts! (is-eq (get status provider-info) STATUS-VERIFIED) ERR-PERMISSION-DENIED)
    (asserts! (<= emergency-level EMERGENCY-LEVEL-CRITICAL) ERR-INVALID-INPUT)
    (asserts! (> (len access-reason) u0) ERR-INVALID-INPUT)
    
    (var-set emergency-counter emergency-id)
    (ok (map-set emergency-protocols
      { emergency-id: emergency-id }
      {
        patient: patient,
        emergency-contact: tx-sender,
        emergency-level: emergency-level,
        accessing-provider: tx-sender,
        access-reason: access-reason,
        initiated-at: current-time,
        expires-at: (+ current-time u7200), ;; 2 hours
        is-active: true,
        authorized-by: none
      }
    ))
  )
)

;; Process insurance claim (insurance company function)
(define-public (process-claim (claim-id uint) (approved-amount uint) (approve bool))
  (let (
    (current-time (unwrap! (get-stacks-block-info? time (- stacks-block-height u1)) ERR-INVALID-INPUT))
    (claim (unwrap! (map-get? insurance-claims { claim-id: claim-id }) ERR-NOT-FOUND))
    (insurance-info (unwrap! (map-get? insurance-companies { company: tx-sender }) ERR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get insurance-company claim)) ERR-UNAUTHORIZED)
    (asserts! (get is-active insurance-info) ERR-PERMISSION-DENIED)
    (asserts! (is-eq (get claim-status claim) CLAIM-SUBMITTED) ERR-INVALID-INPUT)
    
    (ok (map-set insurance-claims
      { claim-id: claim-id }
      (merge claim {
        approved-amount: (if approve approved-amount u0),
        claim-status: (if approve CLAIM-APPROVED CLAIM-DENIED),
        processed-at: (some current-time),
        denial-reason: (if approve none (some "Claim review completed"))
      })
    ))
  )
)

;; Read-only function to get provider information
(define-read-only (get-provider-info (provider principal))
  (map-get? healthcare-providers { provider: provider })
)

;; Read-only function to get access request details
(define-read-only (get-access-request (request-id uint))
  (map-get? access-requests { request-id: request-id })
)

;; Read-only function to get insurance claim details
(define-read-only (get-insurance-claim (claim-id uint))
  (match (map-get? insurance-claims { claim-id: claim-id })
    claim
      (if (or
            (is-eq tx-sender (get patient claim))
            (is-eq tx-sender (get provider claim))
            (is-eq tx-sender (get insurance-company claim))
          )
          (some claim)
          none
      )
    none
  )
)

;; Read-only function to check if provider is verified
(define-read-only (is-provider-verified (provider principal))
  (match (map-get? healthcare-providers { provider: provider })
    provider-info
      (is-eq (get status provider-info) STATUS-VERIFIED)
    false
  )
)

;; Read-only function to get emergency protocol details
(define-read-only (get-emergency-protocol (emergency-id uint))
  (map-get? emergency-protocols { emergency-id: emergency-id })
)

;; Private function to validate provider credentials
(define-private (validate-provider-status (provider principal))
  (match (map-get? healthcare-providers { provider: provider })
    provider-info
      (let (
        (current-time (default-to u0 (get-stacks-block-info? time (- stacks-block-height u1))))
      )
        (and
          (is-eq (get status provider-info) STATUS-VERIFIED)
          (> (get expires-at provider-info) current-time)
        )
      )
    false
  )
)
