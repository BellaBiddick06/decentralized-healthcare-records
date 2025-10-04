;; Medical Vault Contract
;; Stores encrypted medical records with granular patient-controlled access permissions
;; Manages medical history, prescription tracking, and secure sharing mechanisms

;; Error constants
(define-constant ERR-UNAUTHORIZED (err u401))
(define-constant ERR-NOT-FOUND (err u404))
(define-constant ERR-ALREADY-EXISTS (err u409))
(define-constant ERR-INVALID-INPUT (err u400))
(define-constant ERR-EXPIRED (err u410))
(define-constant ERR-PERMISSION-DENIED (err u403))
(define-constant ERR-INVALID-PRESCRIPTION (err u422))

;; Access level constants
(define-constant ACCESS-READ u1)
(define-constant ACCESS-WRITE u2)
(define-constant ACCESS-EMERGENCY u3)
(define-constant ACCESS-FULL u4)

;; Data variables
(define-data-var contract-owner principal tx-sender)
(define-data-var emergency-access-window uint u86400) ;; 24 hours in seconds
(define-data-var record-counter uint u0)
(define-data-var prescription-counter uint u0)

;; Patient medical vault structure
(define-map patient-vaults
  { patient: principal }
  {
    created-at: uint,
    last-updated: uint,
    emergency-contact: (optional principal),
    encryption-key-hash: (buff 32),
    total-records: uint,
    is-active: bool
  }
)

;; Medical records storage
(define-map medical-records
  { record-id: uint }
  {
    patient: principal,
    provider: principal,
    record-type: (string-ascii 50),
    encrypted-data: (buff 1024),
    data-hash: (buff 32),
    created-at: uint,
    last-modified: uint,
    confidentiality-level: uint,
    is-active: bool
  }
)

;; Access permissions for providers
(define-map access-permissions
  { patient: principal, provider: principal }
  {
    access-level: uint,
    granted-at: uint,
    expires-at: uint,
    record-types: (list 10 (string-ascii 50)),
    is-emergency: bool,
    granted-by: principal
  }
)

;; Prescription tracking
(define-map prescriptions
  { prescription-id: uint }
  {
    patient: principal,
    prescriber: principal,
    medication: (string-ascii 100),
    dosage: (string-ascii 50),
    frequency: (string-ascii 50),
    prescribed-at: uint,
    expires-at: uint,
    refills-remaining: uint,
    is-filled: bool,
    pharmacy: (optional principal)
  }
)

;; Drug interactions tracking
(define-map drug-interactions
  { medication-a: (string-ascii 100), medication-b: (string-ascii 100) }
  {
    severity: uint, ;; 1=minor, 2=moderate, 3=severe
    description: (string-ascii 200),
    added-by: principal,
    verified-at: uint
  }
)

;; Audit trail for all access events
(define-map access-audit
  { audit-id: uint }
  {
    accessed-by: principal,
    patient: principal,
    action: (string-ascii 50),
    record-id: (optional uint),
    timestamp: uint,
    access-reason: (string-ascii 100),
    ip-address: (optional (buff 16))
  }
)

;; Initialize patient medical vault
(define-public (create-patient-vault (encryption-key-hash (buff 32)) (emergency-contact (optional principal)))
  (let (
    (patient tx-sender)
    (current-time (unwrap! (get-stacks-block-info? time (- stacks-block-height u1)) ERR-INVALID-INPUT))
  )
    (asserts! (is-none (map-get? patient-vaults { patient: patient })) ERR-ALREADY-EXISTS)
    (asserts! (> (len encryption-key-hash) u0) ERR-INVALID-INPUT)
    
    (ok (map-set patient-vaults
      { patient: patient }
      {
        created-at: current-time,
        last-updated: current-time,
        emergency-contact: emergency-contact,
        encryption-key-hash: encryption-key-hash,
        total-records: u0,
        is-active: true
      }
    ))
  )
)

;; Add medical record to patient vault
(define-public (add-medical-record 
  (patient principal) 
  (record-type (string-ascii 50)) 
  (encrypted-data (buff 1024)) 
  (data-hash (buff 32))
  (confidentiality-level uint)
)
  (let (
    (record-id (+ (var-get record-counter) u1))
    (current-time (unwrap! (get-stacks-block-info? time (- stacks-block-height u1)) ERR-INVALID-INPUT))
    (vault (unwrap! (map-get? patient-vaults { patient: patient }) ERR-NOT-FOUND))
  )
    (asserts! (or (is-eq tx-sender patient) (is-authorized-provider patient tx-sender ACCESS-WRITE)) ERR-UNAUTHORIZED)
    (asserts! (get is-active vault) ERR-PERMISSION-DENIED)
    (asserts! (> (len encrypted-data) u0) ERR-INVALID-INPUT)
    (asserts! (<= confidentiality-level u4) ERR-INVALID-INPUT)
    
    (var-set record-counter record-id)
    (map-set medical-records
      { record-id: record-id }
      {
        patient: patient,
        provider: tx-sender,
        record-type: record-type,
        encrypted-data: encrypted-data,
        data-hash: data-hash,
        created-at: current-time,
        last-modified: current-time,
        confidentiality-level: confidentiality-level,
        is-active: true
      }
    )
    
    ;; Update vault record count
    (map-set patient-vaults
      { patient: patient }
      (merge vault { total-records: (+ (get total-records vault) u1), last-updated: current-time })
    )
    
    (ok record-id)
  )
)

;; Grant access permissions to healthcare provider
(define-public (grant-provider-access 
  (provider principal) 
  (access-level uint) 
  (record-types (list 10 (string-ascii 50)))
  (duration uint)
)
  (let (
    (patient tx-sender)
    (current-time (unwrap! (get-stacks-block-info? time (- stacks-block-height u1)) ERR-INVALID-INPUT))
    (expires-at (+ current-time duration))
  )
    (asserts! (is-some (map-get? patient-vaults { patient: patient })) ERR-NOT-FOUND)
    (asserts! (<= access-level ACCESS-FULL) ERR-INVALID-INPUT)
    (asserts! (> duration u0) ERR-INVALID-INPUT)
    
    (ok (map-set access-permissions
      { patient: patient, provider: provider }
      {
        access-level: access-level,
        granted-at: current-time,
        expires-at: expires-at,
        record-types: record-types,
        is-emergency: false,
        granted-by: patient
      }
    ))
  )
)

;; Add prescription to patient record
(define-public (add-prescription 
  (patient principal)
  (medication (string-ascii 100))
  (dosage (string-ascii 50))
  (frequency (string-ascii 50))
  (duration uint)
  (refills uint)
)
  (let (
    (prescription-id (+ (var-get prescription-counter) u1))
    (current-time (unwrap! (get-stacks-block-info? time (- stacks-block-height u1)) ERR-INVALID-INPUT))
    (expires-at (+ current-time duration))
  )
    (asserts! (is-authorized-provider patient tx-sender ACCESS-WRITE) ERR-UNAUTHORIZED)
    (asserts! (> (len medication) u0) ERR-INVALID-INPUT)
    
    (var-set prescription-counter prescription-id)
    (ok (map-set prescriptions
      { prescription-id: prescription-id }
      {
        patient: patient,
        prescriber: tx-sender,
        medication: medication,
        dosage: dosage,
        frequency: frequency,
        prescribed-at: current-time,
        expires-at: expires-at,
        refills-remaining: refills,
        is-filled: false,
        pharmacy: none
      }
    ))
  )
)

;; Emergency access function for critical care
(define-public (emergency-access-record (patient principal) (record-id uint) (emergency-reason (string-ascii 100)))
  (let (
    (current-time (unwrap! (get-stacks-block-info? time (- stacks-block-height u1)) ERR-INVALID-INPUT))
    (vault (unwrap! (map-get? patient-vaults { patient: patient }) ERR-NOT-FOUND))
    (record (unwrap! (map-get? medical-records { record-id: record-id }) ERR-NOT-FOUND))
  )
    (asserts! (is-eq (get patient record) patient) ERR-UNAUTHORIZED)
    (asserts! (get is-active vault) ERR-PERMISSION-DENIED)
    
    ;; Log emergency access
    (try! (log-access-event tx-sender patient "emergency-access" (some record-id) emergency-reason))
    
    (ok record)
  )
)

;; Read-only function to get patient vault info
(define-read-only (get-patient-vault (patient principal))
  (map-get? patient-vaults { patient: patient })
)

;; Read-only function to get medical record (with permission check)
(define-read-only (get-medical-record (record-id uint))
  (match (map-get? medical-records { record-id: record-id })
    record 
      (if (or 
            (is-eq tx-sender (get patient record))
            (is-authorized-provider (get patient record) tx-sender ACCESS-READ)
          )
          (some record)
          none
      )
    none
  )
)

;; Read-only function to get prescription details
(define-read-only (get-prescription (prescription-id uint))
  (match (map-get? prescriptions { prescription-id: prescription-id })
    prescription
      (if (or
            (is-eq tx-sender (get patient prescription))
            (is-eq tx-sender (get prescriber prescription))
            (is-authorized-provider (get patient prescription) tx-sender ACCESS-READ)
          )
          (some prescription)
          none
      )
    none
  )
)

;; Read-only function to check provider authorization
(define-read-only (is-authorized-provider (patient principal) (provider principal) (required-access uint))
  (match (map-get? access-permissions { patient: patient, provider: provider })
    permission
      (let (
        (current-time (default-to u0 (get-stacks-block-info? time (- stacks-block-height u1))))
      )
        (and 
          (>= (get access-level permission) required-access)
          (> (get expires-at permission) current-time)
        )
      )
    false
  )
)

;; Private function to log access events
(define-private (log-access-event (accessor principal) (patient principal) (action (string-ascii 50)) (record-id (optional uint)) (reason (string-ascii 100)))
  (let (
    (audit-id (+ (var-get record-counter) u1))
    (current-time (unwrap! (get-stacks-block-info? time (- stacks-block-height u1)) ERR-INVALID-INPUT))
  )
    (ok (map-set access-audit
      { audit-id: audit-id }
      {
        accessed-by: accessor,
        patient: patient,
        action: action,
        record-id: record-id,
        timestamp: current-time,
        access-reason: reason,
        ip-address: none
      }
    ))
  )
)
