;; Surgery Center Scheduler Smart Contract
;; Schedule surgical procedures, assign anesthesia teams, prepare equipment, coordinate pre-op, and manage recovery capacity

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-room-occupied (err u103))
(define-constant err-anesthesia-unavailable (err u104))
(define-constant err-equipment-unavailable (err u105))
(define-constant err-unauthorized (err u106))
(define-constant err-invalid-status (err u107))
(define-constant err-recovery-full (err u108))

(define-constant status-scheduled "SCHEDULED")
(define-constant status-pre-op "PRE_OP")
(define-constant status-in-progress "IN_PROGRESS")
(define-constant status-recovery "RECOVERY")
(define-constant status-completed "COMPLETED")
(define-constant status-cancelled "CANCELLED")

;; Data Variables
(define-data-var next-procedure-id uint u1)
(define-data-var next-or-id uint u1)
(define-data-var next-team-id uint u1)
(define-data-var total-recovery-capacity uint u10)
(define-data-var occupied-recovery-beds uint u0)

;; Data Maps
(define-map procedures
  uint
  {
    procedure-id: uint,
    patient: principal,
    surgeon: principal,
    procedure-type: (string-utf8 100),
    scheduled-date: uint,
    duration-minutes: uint,
    or-id: uint,
    anesthesia-team-id: uint,
    status: (string-ascii 20),
    created-at: uint,
    completed-at: (optional uint)
  }
)

(define-map operating-rooms
  uint
  {
    or-name: (string-ascii 20),
    is-available: bool,
    current-procedure: (optional uint),
    equipment-ready: bool
  }
)

(define-map anesthesia-teams
  uint
  {
    team-lead: principal,
    team-name: (string-utf8 50),
    is-available: bool,
    current-procedure: (optional uint),
    credentials-verified: bool
  }
)

(define-map equipment-inventory
  { procedure-id: uint, equipment-name: (string-ascii 50) }
  {
    quantity-required: uint,
    prepared: bool,
    sterilized: bool
  }
)

(define-map pre-op-checklist
  uint
  {
    procedure-id: uint,
    lab-work-complete: bool,
    medical-clearance: bool,
    consent-signed: bool,
    pre-op-instructions: bool,
    completed-at: (optional uint)
  }
)

(define-map recovery-assignments
  uint
  {
    procedure-id: uint,
    bed-number: uint,
    admission-time: uint,
    discharge-time: (optional uint)
  }
)

;; Read-only functions

(define-read-only (get-procedure (procedure-id uint))
  (map-get? procedures procedure-id)
)

(define-read-only (get-operating-room (or-id uint))
  (map-get? operating-rooms or-id)
)

(define-read-only (get-anesthesia-team (team-id uint))
  (map-get? anesthesia-teams team-id)
)

(define-read-only (get-pre-op-checklist (procedure-id uint))
  (map-get? pre-op-checklist procedure-id)
)

(define-read-only (get-recovery-capacity)
  (ok {
    total: (var-get total-recovery-capacity),
    occupied: (var-get occupied-recovery-beds),
    available: (- (var-get total-recovery-capacity) (var-get occupied-recovery-beds))
  })
)

(define-read-only (is-or-available (or-id uint))
  (match (map-get? operating-rooms or-id)
    room (ok (get is-available room))
    err-not-found
  )
)

(define-read-only (is-anesthesia-team-available (team-id uint))
  (match (map-get? anesthesia-teams team-id)
    team (ok (get is-available team))
    err-not-found
  )
)

;; Private functions

(define-private (reserve-or (or-id uint) (procedure-id uint))
  (let ((room (unwrap! (map-get? operating-rooms or-id) err-not-found)))
    (map-set operating-rooms or-id
      (merge room {
        is-available: false,
        current-procedure: (some procedure-id)
      })
    )
    (ok true)
  )
)

(define-private (reserve-anesthesia-team (team-id uint) (procedure-id uint))
  (let ((team (unwrap! (map-get? anesthesia-teams team-id) err-not-found)))
    (map-set anesthesia-teams team-id
      (merge team {
        is-available: false,
        current-procedure: (some procedure-id)
      })
    )
    (ok true)
  )
)

;; Public functions

(define-public (create-operating-room (or-name (string-ascii 20)))
  (let ((or-id (var-get next-or-id)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set operating-rooms or-id {
      or-name: or-name,
      is-available: true,
      current-procedure: none,
      equipment-ready: false
    })
    (var-set next-or-id (+ or-id u1))
    (ok or-id)
  )
)

(define-public (register-anesthesia-team (team-lead principal) (team-name (string-utf8 50)))
  (let ((team-id (var-get next-team-id)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set anesthesia-teams team-id {
      team-lead: team-lead,
      team-name: team-name,
      is-available: true,
      current-procedure: none,
      credentials-verified: true
    })
    (var-set next-team-id (+ team-id u1))
    (ok team-id)
  )
)

(define-public (schedule-procedure
  (patient principal)
  (procedure-type (string-utf8 100))
  (scheduled-date uint)
  (duration-minutes uint)
  (or-id uint)
  (anesthesia-team-id uint))
  (let (
    (procedure-id (var-get next-procedure-id))
    (room (unwrap! (map-get? operating-rooms or-id) err-not-found))
    (team (unwrap! (map-get? anesthesia-teams anesthesia-team-id) err-not-found))
  )
    ;; Verify OR available
    (asserts! (get is-available room) err-room-occupied)
    
    ;; Verify anesthesia team available
    (asserts! (get is-available team) err-anesthesia-unavailable)
    
    ;; Create procedure
    (map-set procedures procedure-id {
      procedure-id: procedure-id,
      patient: patient,
      surgeon: tx-sender,
      procedure-type: procedure-type,
      scheduled-date: scheduled-date,
      duration-minutes: duration-minutes,
      or-id: or-id,
      anesthesia-team-id: anesthesia-team-id,
      status: status-scheduled,
      created-at: block-height,
      completed-at: none
    })
    
    ;; Reserve resources
    (try! (reserve-or or-id procedure-id))
    (try! (reserve-anesthesia-team anesthesia-team-id procedure-id))
    
    ;; Initialize pre-op checklist
    (map-set pre-op-checklist procedure-id {
      procedure-id: procedure-id,
      lab-work-complete: false,
      medical-clearance: false,
      consent-signed: false,
      pre-op-instructions: false,
      completed-at: none
    })
    
    (var-set next-procedure-id (+ procedure-id u1))
    (ok procedure-id)
  )
)

(define-public (update-pre-op-checklist
  (procedure-id uint)
  (lab-work bool)
  (clearance bool)
  (consent bool)
  (instructions bool))
  (let ((checklist (unwrap! (map-get? pre-op-checklist procedure-id) err-not-found)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set pre-op-checklist procedure-id
      (merge checklist {
        lab-work-complete: lab-work,
        medical-clearance: clearance,
        consent-signed: consent,
        pre-op-instructions: instructions,
        completed-at: (if (and lab-work clearance consent instructions)
                        (some block-height)
                        none)
      })
    )
    (ok true)
  )
)

(define-public (prepare-equipment
  (procedure-id uint)
  (equipment-name (string-ascii 50))
  (quantity uint))
  (begin
    (asserts! (is-some (map-get? procedures procedure-id)) err-not-found)
    (map-set equipment-inventory
      { procedure-id: procedure-id, equipment-name: equipment-name }
      {
        quantity-required: quantity,
        prepared: true,
        sterilized: true
      }
    )
    (ok true)
  )
)

(define-public (start-procedure (procedure-id uint))
  (let ((procedure (unwrap! (map-get? procedures procedure-id) err-not-found)))
    (asserts! (or (is-eq tx-sender (get surgeon procedure)) (is-eq tx-sender contract-owner))
      err-unauthorized)
    (asserts! (is-eq (get status procedure) status-scheduled) err-invalid-status)
    
    (map-set procedures procedure-id
      (merge procedure { status: status-in-progress })
    )
    (ok true)
  )
)

(define-public (complete-procedure (procedure-id uint))
  (let ((procedure (unwrap! (map-get? procedures procedure-id) err-not-found)))
    (asserts! (or (is-eq tx-sender (get surgeon procedure)) (is-eq tx-sender contract-owner))
      err-unauthorized)
    (asserts! (is-eq (get status procedure) status-in-progress) err-invalid-status)
    
    ;; Release OR and anesthesia team
    (let (
      (room (unwrap! (map-get? operating-rooms (get or-id procedure)) err-not-found))
      (team (unwrap! (map-get? anesthesia-teams (get anesthesia-team-id procedure)) err-not-found))
    )
      (map-set operating-rooms (get or-id procedure)
        (merge room { is-available: true, current-procedure: none })
      )
      (map-set anesthesia-teams (get anesthesia-team-id procedure)
        (merge team { is-available: true, current-procedure: none })
      )
    )
    
    ;; Update procedure status
    (map-set procedures procedure-id
      (merge procedure {
        status: status-recovery,
        completed-at: (some block-height)
      })
    )
    
    ;; Assign recovery bed
    (asserts! (< (var-get occupied-recovery-beds) (var-get total-recovery-capacity))
      err-recovery-full)
    
    (map-set recovery-assignments procedure-id {
      procedure-id: procedure-id,
      bed-number: (+ (var-get occupied-recovery-beds) u1),
      admission-time: block-height,
      discharge-time: none
    })
    
    (var-set occupied-recovery-beds (+ (var-get occupied-recovery-beds) u1))
    (ok true)
  )
)

(define-public (discharge-patient (procedure-id uint))
  (let (
    (procedure (unwrap! (map-get? procedures procedure-id) err-not-found))
    (recovery (unwrap! (map-get? recovery-assignments procedure-id) err-not-found))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get status procedure) status-recovery) err-invalid-status)
    
    ;; Update recovery assignment
    (map-set recovery-assignments procedure-id
      (merge recovery { discharge-time: (some block-height) })
    )
    
    ;; Update procedure status
    (map-set procedures procedure-id
      (merge procedure { status: status-completed })
    )
    
    ;; Release recovery bed
    (var-set occupied-recovery-beds (- (var-get occupied-recovery-beds) u1))
    (ok true)
  )
)

(define-public (cancel-procedure (procedure-id uint))
  (let ((procedure (unwrap! (map-get? procedures procedure-id) err-not-found)))
    (asserts! (or (is-eq tx-sender (get surgeon procedure)) (is-eq tx-sender contract-owner))
      err-unauthorized)
    
    ;; Release resources
    (let (
      (room (unwrap! (map-get? operating-rooms (get or-id procedure)) err-not-found))
      (team (unwrap! (map-get? anesthesia-teams (get anesthesia-team-id procedure)) err-not-found))
    )
      (map-set operating-rooms (get or-id procedure)
        (merge room { is-available: true, current-procedure: none })
      )
      (map-set anesthesia-teams (get anesthesia-team-id procedure)
        (merge team { is-available: true, current-procedure: none })
      )
    )
    
    ;; Update procedure status
    (map-set procedures procedure-id
      (merge procedure { status: status-cancelled })
    )
    (ok true)
  )
)

