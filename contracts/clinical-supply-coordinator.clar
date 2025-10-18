;; clinical-supply-coordinator
;; Manages pharmaceutical clinical trial supply chain operations, patient kit assembly,
;; inventory tracking across multiple sites, and ensures supply continuity

;; constants
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-SITE-NOT-FOUND (err u101))
(define-constant ERR-INSUFFICIENT-INVENTORY (err u102))
(define-constant ERR-INVALID-PARAMETERS (err u103))
(define-constant ERR-KIT-ALREADY-EXISTS (err u104))
(define-constant ERR-BATCH-EXPIRED (err u105))
(define-constant ERR-SITE-ALREADY-REGISTERED (err u106))
(define-constant ERR-DRUG-NOT-FOUND (err u107))
(define-constant MAX-SITES u1000)
(define-constant MAX-DRUGS u5000)
(define-constant CONTRACT-OWNER tx-sender)

;; data vars
(define-data-var next-site-id uint u1)
(define-data-var next-kit-id uint u1)
(define-data-var next-batch-id uint u1)
(define-data-var total-sites uint u0)
(define-data-var emergency-protocol-active bool false)

;; data maps
(define-map clinical-sites
  { site-id: uint }
  {
    location: (string-ascii 100),
    capacity: uint,
    status: (string-ascii 20),
    coordinator: principal,
    registered-at: uint
  }
)

(define-map site-inventory
  { site-id: uint, drug-id: uint }
  {
    quantity: uint,
    batch-number: (string-ascii 50),
    expiration-date: uint,
    temperature-range: { min: int, max: int },
    last-updated: uint
  }
)

(define-map patient-kits
  { kit-id: uint }
  {
    patient-id: (string-ascii 50),
    site-id: uint,
    components: (list 10 uint),
    assembly-date: uint,
    status: (string-ascii 20),
    assigned-by: principal
  }
)

(define-map drug-definitions
  { drug-id: uint }
  {
    name: (string-ascii 100),
    dosage-form: (string-ascii 50),
    strength: (string-ascii 30),
    storage-requirements: (string-ascii 100),
    shelf-life: uint
  }
)

(define-map batch-tracking
  { batch-id: uint }
  {
    drug-id: uint,
    manufacturing-date: uint,
    expiration-date: uint,
    quantity-produced: uint,
    quality-status: (string-ascii 20),
    distribution-sites: (list 20 uint)
  }
)

(define-map supply-requests
  { request-id: uint }
  {
    site-id: uint,
    drug-id: uint,
    requested-quantity: uint,
    urgency-level: (string-ascii 20),
    request-date: uint,
    status: (string-ascii 20)
  }
)

(define-map authorized-coordinators
  { coordinator: principal }
  { authorized: bool, role: (string-ascii 30) }
)

;; public functions

;; Register a new clinical site
(define-public (register-site (location (string-ascii 100)) (capacity uint) (coordinator principal))
  (let
    (
      (site-id (var-get next-site-id))
    )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (> capacity u0) ERR-INVALID-PARAMETERS)
    (asserts! (< (var-get total-sites) MAX-SITES) ERR-INVALID-PARAMETERS)
    (asserts! (is-none (map-get? clinical-sites { site-id: site-id })) ERR-SITE-ALREADY-REGISTERED)
    
    (map-set clinical-sites
      { site-id: site-id }
      {
        location: location,
        capacity: capacity,
        status: "active",
        coordinator: coordinator,
        registered-at: stacks-block-height
      }
    )
    
    (map-set authorized-coordinators
      { coordinator: coordinator }
      { authorized: true, role: "site-coordinator" }
    )
    
    (var-set next-site-id (+ site-id u1))
    (var-set total-sites (+ (var-get total-sites) u1))
    
    (ok site-id)
  )
)

;; Register a new drug definition
(define-public (register-drug (name (string-ascii 100)) (dosage-form (string-ascii 50)) (strength (string-ascii 30)) (storage-requirements (string-ascii 100)) (shelf-life uint))
  (let
    (
      (drug-id (+ (var-get next-batch-id) u10000)) ;; Offset for drug IDs
    )
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-coordinator-authorized tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (> shelf-life u0) ERR-INVALID-PARAMETERS)
    
    (map-set drug-definitions
      { drug-id: drug-id }
      {
        name: name,
        dosage-form: dosage-form,
        strength: strength,
        storage-requirements: storage-requirements,
        shelf-life: shelf-life
      }
    )
    
    (ok drug-id)
  )
)

;; Add inventory to a site
(define-public (add-inventory (site-id uint) (drug-id uint) (quantity uint) (batch-number (string-ascii 50)) (expiration-date uint) (temp-min int) (temp-max int))
  (let
    (
      (site (unwrap! (map-get? clinical-sites { site-id: site-id }) ERR-SITE-NOT-FOUND))
      (current-inventory (default-to { quantity: u0, batch-number: "", expiration-date: u0, temperature-range: { min: 0, max: 0 }, last-updated: u0 }
                            (map-get? site-inventory { site-id: site-id, drug-id: drug-id })))
    )
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-eq tx-sender (get coordinator site)) (is-coordinator-authorized tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (> quantity u0) ERR-INVALID-PARAMETERS)
    (asserts! (> expiration-date stacks-block-height) ERR-BATCH-EXPIRED)
    
    (map-set site-inventory
      { site-id: site-id, drug-id: drug-id }
      {
        quantity: (+ (get quantity current-inventory) quantity),
        batch-number: batch-number,
        expiration-date: expiration-date,
        temperature-range: { min: temp-min, max: temp-max },
        last-updated: stacks-block-height
      }
    )
    
    (ok true)
  )
)

;; Assemble a patient kit
(define-public (assemble-kit (patient-id (string-ascii 50)) (site-id uint) (components (list 10 uint)))
  (let
    (
      (kit-id (var-get next-kit-id))
      (site (unwrap! (map-get? clinical-sites { site-id: site-id }) ERR-SITE-NOT-FOUND))
    )
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-eq tx-sender (get coordinator site)) (is-coordinator-authorized tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (> (len components) u0) ERR-INVALID-PARAMETERS)
    (asserts! (is-none (map-get? patient-kits { kit-id: kit-id })) ERR-KIT-ALREADY-EXISTS)
    
    ;; Verify inventory availability for all components
    (asserts! (check-components-availability site-id components) ERR-INSUFFICIENT-INVENTORY)
    
    ;; Deduct components from inventory
    (try! (deduct-components-from-inventory site-id components))
    
    (map-set patient-kits
      { kit-id: kit-id }
      {
        patient-id: patient-id,
        site-id: site-id,
        components: components,
        assembly-date: stacks-block-height,
        status: "assembled",
        assigned-by: tx-sender
      }
    )
    
    (var-set next-kit-id (+ kit-id u1))
    
    (ok kit-id)
  )
)

;; Request supply replenishment
(define-public (request-supply (site-id uint) (drug-id uint) (quantity uint) (urgency (string-ascii 20)))
  (let
    (
      (request-id (+ (var-get next-kit-id) u5000)) ;; Offset for request IDs
      (site (unwrap! (map-get? clinical-sites { site-id: site-id }) ERR-SITE-NOT-FOUND))
    )
    (asserts! (or (is-eq tx-sender (get coordinator site)) (is-coordinator-authorized tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (> quantity u0) ERR-INVALID-PARAMETERS)
    
    (map-set supply-requests
      { request-id: request-id }
      {
        site-id: site-id,
        drug-id: drug-id,
        requested-quantity: quantity,
        urgency-level: urgency,
        request-date: stacks-block-height,
        status: "pending"
      }
    )
    
    (ok request-id)
  )
)

;; Activate emergency protocol
(define-public (activate-emergency-protocol)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set emergency-protocol-active true)
    (ok true)
  )
)

;; Distribute kit to patient
(define-public (distribute-kit (kit-id uint) (distribution-date uint))
  (let
    (
      (kit (unwrap! (map-get? patient-kits { kit-id: kit-id }) ERR-INVALID-PARAMETERS))
      (site (unwrap! (map-get? clinical-sites { site-id: (get site-id kit) }) ERR-SITE-NOT-FOUND))
    )
    (asserts! (or (is-eq tx-sender (get coordinator site)) (is-coordinator-authorized tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status kit) "assembled") ERR-INVALID-PARAMETERS)
    
    (map-set patient-kits
      { kit-id: kit-id }
      (merge kit { status: "distributed" })
    )
    
    (ok true)
  )
)

;; read only functions

;; Get site information
(define-read-only (get-site-info (site-id uint))
  (map-get? clinical-sites { site-id: site-id })
)

;; Get site inventory
(define-read-only (get-site-inventory (site-id uint) (drug-id uint))
  (map-get? site-inventory { site-id: site-id, drug-id: drug-id })
)

;; Get patient kit information
(define-read-only (get-kit-info (kit-id uint))
  (map-get? patient-kits { kit-id: kit-id })
)

;; Get drug definition
(define-read-only (get-drug-info (drug-id uint))
  (map-get? drug-definitions { drug-id: drug-id })
)

;; Check if coordinator is authorized
(define-read-only (is-coordinator-authorized (coordinator principal))
  (default-to false (get authorized (map-get? authorized-coordinators { coordinator: coordinator })))
)

;; Get total sites count
(define-read-only (get-total-sites)
  (var-get total-sites)
)

;; Check emergency protocol status
(define-read-only (is-emergency-active)
  (var-get emergency-protocol-active)
)

;; Calculate inventory value for site
(define-read-only (calculate-site-inventory-value (site-id uint) (drug-ids (list 50 uint)))
  (fold calculate-drug-inventory drug-ids u0)
)

;; private functions

;; Check if all components are available in inventory
(define-private (check-components-availability (site-id uint) (components (list 10 uint)))
  (get available (fold check-single-component-availability components { site-id: site-id, available: true }))
)

;; Check single component availability
(define-private (check-single-component-availability (component uint) (context { site-id: uint, available: bool }))
  (let
    (
      (inventory (map-get? site-inventory { site-id: (get site-id context), drug-id: component }))
    )
    {
      site-id: (get site-id context),
      available: (and (get available context) 
                      (match inventory 
                        some-inventory (> (get quantity some-inventory) u0)
                        false))
    }
  )
)

;; Deduct components from site inventory
(define-private (deduct-components-from-inventory (site-id uint) (components (list 10 uint)))
  (get success (fold deduct-single-component components { site-id: site-id, success: (ok true) }))
)

;; Deduct single component from inventory
(define-private (deduct-single-component (component uint) (context { site-id: uint, success: (response bool uint) }))
  (match (get success context)
    success-value (match (map-get? site-inventory { site-id: (get site-id context), drug-id: component })
                    some-inventory (if (> (get quantity some-inventory) u0)
                                     (begin
                                       (map-set site-inventory
                                         { site-id: (get site-id context), drug-id: component }
                                         (merge some-inventory { quantity: (- (get quantity some-inventory) u1), last-updated: stacks-block-height })
                                       )
                                       { site-id: (get site-id context), success: (ok true) }
                                     )
                                     { site-id: (get site-id context), success: ERR-INSUFFICIENT-INVENTORY }
                                   )
                    { site-id: (get site-id context), success: (err u999) }
                  )
    error-value context
  )
)

;; Calculate drug inventory value helper
(define-private (calculate-drug-inventory (drug-id uint) (context uint))
  (+ context u1) ;; Simplified calculation
)

