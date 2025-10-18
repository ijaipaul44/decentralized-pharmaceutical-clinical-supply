;; temperature-compliance-monitor
;; Monitors pharmaceutical clinical supply temperature compliance and storage conditions,
;; tracks cold chain requirements, alerts to temperature excursions, ensures drug integrity

;; constants
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-INVALID-TEMPERATURE (err u201))
(define-constant ERR-STORAGE-NOT-FOUND (err u202))
(define-constant ERR-BATCH-NOT-FOUND (err u203))
(define-constant ERR-EXCURSION-LIMIT-EXCEEDED (err u204))
(define-constant ERR-INVALID-PARAMETERS (err u205))
(define-constant ERR-STORAGE-ALREADY-EXISTS (err u206))
(define-constant ERR-SENSOR-NOT-FOUND (err u207))
(define-constant MAX-TEMPERATURE 50) ;; Celsius
(define-constant MIN-TEMPERATURE -80) ;; Celsius
(define-constant MAX-EXCURSIONS u10)
(define-constant ALERT-THRESHOLD u3)
(define-constant CONTRACT-OWNER tx-sender)

;; data vars
(define-data-var next-storage-id uint u1)
(define-data-var next-sensor-id uint u1)
(define-data-var next-alert-id uint u1)
(define-data-var total-storage-units uint u0)
(define-data-var compliance-officer principal tx-sender)

;; data maps
(define-map storage-units
  { storage-id: uint }
  {
    location: (string-ascii 100),
    storage-type: (string-ascii 30),
    target-temp-min: int,
    target-temp-max: int,
    humidity-range: { min: uint, max: uint },
    capacity: uint,
    status: (string-ascii 20),
    last-maintenance: uint
  }
)

(define-map temperature-logs
  { log-id: uint }
  {
    storage-id: uint,
    sensor-id: uint,
    temperature: int,
    humidity: uint,
    timestamp: uint,
    recorded-by: principal,
    batch-affected: (list 10 uint)
  }
)

(define-map temperature-sensors
  { sensor-id: uint }
  {
    storage-id: uint,
    sensor-type: (string-ascii 30),
    calibration-date: uint,
    accuracy-range: int,
    status: (string-ascii 20),
    last-reading: uint
  }
)

(define-map batch-storage-mapping
  { batch-id: uint }
  {
    storage-id: uint,
    storage-start: uint,
    storage-end: uint,
    required-temp-min: int,
    required-temp-max: int,
    compliance-status: (string-ascii 20)
  }
)

(define-map temperature-excursions
  { excursion-id: uint }
  {
    storage-id: uint,
    batch-id: uint,
    start-time: uint,
    end-time: uint,
    severity: (string-ascii 20),
    temperature-recorded: int,
    impact-assessment: (string-ascii 200),
    resolution-status: (string-ascii 30)
  }
)

(define-map compliance-alerts
  { alert-id: uint }
  {
    storage-id: uint,
    alert-type: (string-ascii 30),
    severity-level: uint,
    triggered-at: uint,
    message: (string-ascii 200),
    acknowledged: bool,
    resolved: bool
  }
)

(define-map authorized-monitors
  { monitor: principal }
  { authorized: bool, role: (string-ascii 30), sites: (list 20 uint) }
)

(define-map quality-standards
  { standard-id: uint }
  {
    name: (string-ascii 50),
    temperature-range: { min: int, max: int },
    max-excursion-duration: uint,
    max-daily-excursions: uint,
    compliance-threshold: uint
  }
)

;; public functions

;; Register a new storage unit
(define-public (register-storage-unit (location (string-ascii 100)) (storage-type (string-ascii 30)) (temp-min int) (temp-max int) (humidity-min uint) (humidity-max uint) (capacity uint))
  (let
    (
      (storage-id (var-get next-storage-id))
    )
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-monitor-authorized tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= temp-min MIN-TEMPERATURE) (<= temp-max MAX-TEMPERATURE)) ERR-INVALID-TEMPERATURE)
    (asserts! (> capacity u0) ERR-INVALID-PARAMETERS)
    (asserts! (is-none (map-get? storage-units { storage-id: storage-id })) ERR-STORAGE-ALREADY-EXISTS)
    
    (map-set storage-units
      { storage-id: storage-id }
      {
        location: location,
        storage-type: storage-type,
        target-temp-min: temp-min,
        target-temp-max: temp-max,
        humidity-range: { min: humidity-min, max: humidity-max },
        capacity: capacity,
        status: "active",
        last-maintenance: stacks-block-height
      }
    )
    
    (var-set next-storage-id (+ storage-id u1))
    (var-set total-storage-units (+ (var-get total-storage-units) u1))
    
    (ok storage-id)
  )
)

;; Register a temperature sensor
(define-public (register-sensor (storage-id uint) (sensor-type (string-ascii 30)) (accuracy-range int))
  (let
    (
      (sensor-id (var-get next-sensor-id))
      (storage (unwrap! (map-get? storage-units { storage-id: storage-id }) ERR-STORAGE-NOT-FOUND))
    )
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-monitor-authorized tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (> accuracy-range 0) ERR-INVALID-PARAMETERS)
    
    (map-set temperature-sensors
      { sensor-id: sensor-id }
      {
        storage-id: storage-id,
        sensor-type: sensor-type,
        calibration-date: stacks-block-height,
        accuracy-range: accuracy-range,
        status: "active",
        last-reading: stacks-block-height
      }
    )
    
    (var-set next-sensor-id (+ sensor-id u1))
    
    (ok sensor-id)
  )
)

;; Log temperature reading
(define-public (log-temperature (storage-id uint) (sensor-id uint) (temperature int) (humidity uint) (batch-ids (list 10 uint)))
  (let
    (
      (log-id (+ (* stacks-block-height u1000) storage-id)) ;; Unique log ID
      (storage (unwrap! (map-get? storage-units { storage-id: storage-id }) ERR-STORAGE-NOT-FOUND))
      (sensor (unwrap! (map-get? temperature-sensors { sensor-id: sensor-id }) ERR-SENSOR-NOT-FOUND))
    )
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-monitor-authorized tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= temperature MIN-TEMPERATURE) (<= temperature MAX-TEMPERATURE)) ERR-INVALID-TEMPERATURE)
    (asserts! (is-eq (get storage-id sensor) storage-id) ERR-INVALID-PARAMETERS)
    
    ;; Log the temperature reading
    (map-set temperature-logs
      { log-id: log-id }
      {
        storage-id: storage-id,
        sensor-id: sensor-id,
        temperature: temperature,
        humidity: humidity,
        timestamp: stacks-block-height,
        recorded-by: tx-sender,
        batch-affected: batch-ids
      }
    )
    
    ;; Check for temperature excursions
    (try! (check-temperature-compliance storage-id temperature batch-ids))
    
    ;; Update sensor last reading
    (map-set temperature-sensors
      { sensor-id: sensor-id }
      (merge sensor { last-reading: stacks-block-height })
    )
    
    (ok log-id)
  )
)

;; Assign batch to storage
(define-public (assign-batch-storage (batch-id uint) (storage-id uint) (temp-min int) (temp-max int))
  (let
    (
      (storage (unwrap! (map-get? storage-units { storage-id: storage-id }) ERR-STORAGE-NOT-FOUND))
    )
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-monitor-authorized tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= temp-min MIN-TEMPERATURE) (<= temp-max MAX-TEMPERATURE)) ERR-INVALID-TEMPERATURE)
    
    (map-set batch-storage-mapping
      { batch-id: batch-id }
      {
        storage-id: storage-id,
        storage-start: stacks-block-height,
        storage-end: u0, ;; Will be set when batch is moved
        required-temp-min: temp-min,
        required-temp-max: temp-max,
        compliance-status: "monitoring"
      }
    )
    
    (ok true)
  )
)

;; Report temperature excursion
(define-public (report-excursion (storage-id uint) (batch-id uint) (start-time uint) (end-time uint) (severity (string-ascii 20)) (temp-recorded int) (impact (string-ascii 200)))
  (let
    (
      (excursion-id (+ (var-get next-alert-id) u2000)) ;; Offset for excursion IDs
      (storage (unwrap! (map-get? storage-units { storage-id: storage-id }) ERR-STORAGE-NOT-FOUND))
    )
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-monitor-authorized tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (> end-time start-time) ERR-INVALID-PARAMETERS)
    
    (map-set temperature-excursions
      { excursion-id: excursion-id }
      {
        storage-id: storage-id,
        batch-id: batch-id,
        start-time: start-time,
        end-time: end-time,
        severity: severity,
        temperature-recorded: temp-recorded,
        impact-assessment: impact,
        resolution-status: "investigating"
      }
    )
    
    ;; Create compliance alert
    (unwrap-panic (create-compliance-alert storage-id "temperature-excursion" u3 "Temperature excursion detected"))
    
    (ok excursion-id)
  )
)

;; Verify batch compliance
(define-public (verify-batch-compliance (batch-id uint))
  (let
    (
      (batch-storage (unwrap! (map-get? batch-storage-mapping { batch-id: batch-id }) ERR-BATCH-NOT-FOUND))
      (compliance-score (calculate-compliance-score batch-id (get storage-id batch-storage)))
    )
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-monitor-authorized tx-sender) (is-eq tx-sender (var-get compliance-officer))) ERR-NOT-AUTHORIZED)
    
    (let
      (
        (compliance-status (if (>= compliance-score u95) "compliant" 
                               (if (>= compliance-score u80) "minor-deviation" "major-deviation")))
      )
      (map-set batch-storage-mapping
        { batch-id: batch-id }
        (merge batch-storage { compliance-status: compliance-status })
      )
      
      (ok { compliance-score: compliance-score, status: compliance-status })
    )
  )
)

;; Acknowledge alert
(define-public (acknowledge-alert (alert-id uint))
  (let
    (
      (alert (unwrap! (map-get? compliance-alerts { alert-id: alert-id }) ERR-INVALID-PARAMETERS))
    )
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-eq tx-sender (var-get compliance-officer)) (is-monitor-authorized tx-sender)) ERR-NOT-AUTHORIZED)
    
    (map-set compliance-alerts
      { alert-id: alert-id }
      (merge alert { acknowledged: true })
    )
    
    (ok true)
  )
)

;; Update compliance officer
(define-public (set-compliance-officer (officer principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set compliance-officer officer)
    (ok true)
  )
)

;; read only functions

;; Get storage unit information
(define-read-only (get-storage-info (storage-id uint))
  (map-get? storage-units { storage-id: storage-id })
)

;; Get temperature log
(define-read-only (get-temperature-log (log-id uint))
  (map-get? temperature-logs { log-id: log-id })
)

;; Get sensor information
(define-read-only (get-sensor-info (sensor-id uint))
  (map-get? temperature-sensors { sensor-id: sensor-id })
)

;; Get batch storage mapping
(define-read-only (get-batch-storage (batch-id uint))
  (map-get? batch-storage-mapping { batch-id: batch-id })
)

;; Get excursion details
(define-read-only (get-excursion-info (excursion-id uint))
  (map-get? temperature-excursions { excursion-id: excursion-id })
)

;; Check if monitor is authorized
(define-read-only (is-monitor-authorized (monitor principal))
  (default-to false (get authorized (map-get? authorized-monitors { monitor: monitor })))
)

;; Get compliance alerts count for storage
(define-read-only (get-alert-count (storage-id uint))
  (get-alerts-for-storage storage-id)
)

;; Calculate compliance score
(define-read-only (calculate-compliance-score (batch-id uint) (storage-id uint))
  (let
    (
      (base-score u100)
      (excursion-penalty u5) ;; 5% penalty per excursion
    )
    ;; Simplified calculation - in real implementation would analyze all temperature logs
    (- base-score (* excursion-penalty u1)) ;; Assume 1 minor excursion for demo
  )
)

;; Get current compliance status
(define-read-only (get-compliance-status (batch-id uint))
  (match (map-get? batch-storage-mapping { batch-id: batch-id })
    batch-info (ok (get compliance-status batch-info))
    ERR-BATCH-NOT-FOUND
  )
)

;; private functions

;; Check temperature compliance and create alerts if needed
(define-private (check-temperature-compliance (storage-id uint) (temperature int) (batch-ids (list 10 uint)))
  (let
    (
      (storage (unwrap! (map-get? storage-units { storage-id: storage-id }) ERR-STORAGE-NOT-FOUND))
      (temp-min (get target-temp-min storage))
      (temp-max (get target-temp-max storage))
    )
    (if (or (< temperature temp-min) (> temperature temp-max))
      (begin
        (unwrap-panic (create-compliance-alert storage-id "temperature-deviation" u2 "Temperature out of range"))
        (ok true)
      )
      (ok true)
    )
  )
)

;; Create compliance alert
(define-private (create-compliance-alert (storage-id uint) (alert-type (string-ascii 30)) (severity uint) (message (string-ascii 200)))
  (let
    (
      (alert-id (var-get next-alert-id))
    )
    (map-set compliance-alerts
      { alert-id: alert-id }
      {
        storage-id: storage-id,
        alert-type: alert-type,
        severity-level: severity,
        triggered-at: stacks-block-height,
        message: message,
        acknowledged: false,
        resolved: false
      }
    )
    
    (var-set next-alert-id (+ alert-id u1))
    (ok alert-id)
  )
)

;; Get alerts count for storage unit
(define-private (get-alerts-for-storage (storage-id uint))
  ;; Simplified - would iterate through alerts in real implementation
  u1 ;; Return 1 for demo purposes
)

