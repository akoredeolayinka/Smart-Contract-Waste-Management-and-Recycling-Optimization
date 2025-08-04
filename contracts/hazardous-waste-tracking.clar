;; Hazardous Waste Tracking Contract
;; Ensures proper disposal of batteries, electronics, and chemical waste

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u500))
(define-constant ERR-INVALID-INPUT (err u501))
(define-constant ERR-WASTE-NOT-FOUND (err u502))
(define-constant ERR-TRANSFER-NOT-FOUND (err u503))
(define-constant ERR-INVALID-STATUS (err u504))

;; Data Variables
(define-data-var next-waste-id uint u1)
(define-data-var next-transfer-id uint u1)
(define-data-var total-hazardous-processed uint u0)

;; Data Maps
(define-map hazardous-waste-items uint {
  waste-type: (string-ascii 30),
  quantity: uint,
  unit: (string-ascii 10),
  hazard-class: (string-ascii 20),
  generator: principal,
  generation-date: uint,
  current-location: (string-ascii 100),
  disposal-status: (string-ascii 20),
  compliance-score: uint
})

(define-map transfer-records uint {
  waste-id: uint,
  from-location: (string-ascii 100),
  to-location: (string-ascii 100),
  transporter: principal,
  transfer-date: uint,
  manifest-number: (string-ascii 50),
  compliance-verified: bool,
  chain-of-custody: (list 10 principal)
})

(define-map disposal-facilities (string-ascii 100) {
  facility-name: (string-ascii 50),
  license-number: (string-ascii 30),
  authorized-waste-types: (list 20 (string-ascii 30)),
  capacity-limit: uint,
  current-inventory: uint,
  compliance-rating: uint,
  last-inspection: uint
})

(define-map authorized-handlers principal bool)
(define-map waste-type-regulations (string-ascii 30) {
  max-storage-time: uint,
  required-permits: (list 5 (string-ascii 20)),
  disposal-methods: (list 5 (string-ascii 30)),
  environmental-impact: uint
})

;; Authorization Functions
(define-public (add-authorized-handler (handler principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (ok (map-set authorized-handlers handler true))
  )
)

(define-private (is-authorized-handler)
  (or (is-eq tx-sender CONTRACT-OWNER)
      (default-to false (map-get? authorized-handlers tx-sender))
  )
)

;; Waste Registration Functions
(define-public (register-hazardous-waste
  (waste-type (string-ascii 30))
  (quantity uint)
  (unit (string-ascii 10))
  (hazard-class (string-ascii 20))
  (current-location (string-ascii 100)))

  (let ((waste-id (var-get next-waste-id)))
    (asserts! (is-authorized-handler) ERR-NOT-AUTHORIZED)
    (asserts! (> quantity u0) ERR-INVALID-INPUT)
    (asserts! (> (len waste-type) u0) ERR-INVALID-INPUT)
    (asserts! (> (len current-location) u0) ERR-INVALID-INPUT)

    (let ((compliance-score (calculate-initial-compliance waste-type hazard-class)))
      (map-set hazardous-waste-items waste-id {
        waste-type: waste-type,
        quantity: quantity,
        unit: unit,
        hazard-class: hazard-class,
        generator: tx-sender,
        generation-date: block-height,
        current-location: current-location,
        disposal-status: "generated",
        compliance-score: compliance-score
      })

      (var-set next-waste-id (+ waste-id u1))
      (ok waste-id)
    )
  )
)

(define-private (calculate-initial-compliance (waste-type (string-ascii 30)) (hazard-class (string-ascii 20)))
  (let ((base-score u100)
        (hazard-penalty (if (is-eq hazard-class "high") u20
                          (if (is-eq hazard-class "medium") u10 u0))))
    (- base-score hazard-penalty)
  )
)

;; Transfer and Chain of Custody Functions
(define-public (create-transfer-record
  (waste-id uint)
  (to-location (string-ascii 100))
  (manifest-number (string-ascii 50))
  (chain-of-custody (list 10 principal)))

  (let ((waste-data (unwrap! (map-get? hazardous-waste-items waste-id) ERR-WASTE-NOT-FOUND))
        (transfer-id (var-get next-transfer-id)))

    (asserts! (is-authorized-handler) ERR-NOT-AUTHORIZED)
    (asserts! (> (len to-location) u0) ERR-INVALID-INPUT)
    (asserts! (> (len manifest-number) u0) ERR-INVALID-INPUT)

    ;; Verify compliance before transfer
    (let ((compliance-verified (>= (get compliance-score waste-data) u70)))

      (map-set transfer-records transfer-id {
        waste-id: waste-id,
        from-location: (get current-location waste-data),
        to-location: to-location,
        transporter: tx-sender,
        transfer-date: block-height,
        manifest-number: manifest-number,
        compliance-verified: compliance-verified,
        chain-of-custody: chain-of-custody
      })

      ;; Update waste location and status
      (map-set hazardous-waste-items waste-id (merge waste-data {
        current-location: to-location,
        disposal-status: "in-transit"
      }))

      (var-set next-transfer-id (+ transfer-id u1))
      (ok transfer-id)
    )
  )
)

(define-public (confirm-waste-receipt (transfer-id uint))
  (let ((transfer-data (unwrap! (map-get? transfer-records transfer-id) ERR-TRANSFER-NOT-FOUND))
        (waste-data (unwrap! (map-get? hazardous-waste-items (get waste-id transfer-data)) ERR-WASTE-NOT-FOUND)))

    (asserts! (is-authorized-handler) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get disposal-status waste-data) "in-transit") ERR-INVALID-STATUS)

    ;; Update waste status to received
    (map-set hazardous-waste-items (get waste-id transfer-data) (merge waste-data {
      disposal-status: "received"
    }))

    ;; Update facility inventory if it's a disposal facility
    (update-facility-inventory (get to-location transfer-data) (get quantity waste-data))

    (ok true)
  )
)

;; Disposal Functions
(define-public (process-waste-disposal (waste-id uint) (disposal-method (string-ascii 30)))
  (let ((waste-data (unwrap! (map-get? hazardous-waste-items waste-id) ERR-WASTE-NOT-FOUND)))
    (asserts! (is-authorized-handler) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get disposal-status waste-data) "received") ERR-INVALID-STATUS)
    (asserts! (> (len disposal-method) u0) ERR-INVALID-INPUT)

    ;; Verify disposal method is appropriate for waste type
    (asserts! (is-valid-disposal-method (get waste-type waste-data) disposal-method) ERR-INVALID-INPUT)

    ;; Update waste status to disposed
    (map-set hazardous-waste-items waste-id (merge waste-data {
      disposal-status: "disposed"
    }))

    ;; Update total processed
    (var-set total-hazardous-processed (+ (var-get total-hazardous-processed) (get quantity waste-data)))

    (ok true)
  )
)

(define-private (is-valid-disposal-method (waste-type (string-ascii 30)) (disposal-method (string-ascii 30)))
  ;; Simplified validation - in practice, this would check against regulations
  (or (is-eq disposal-method "incineration")
      (is-eq disposal-method "chemical-treatment")
      (is-eq disposal-method "secure-landfill")
      (is-eq disposal-method "recycling"))
)

;; Facility Management
(define-public (register-disposal-facility
  (location (string-ascii 100))
  (facility-name (string-ascii 50))
  (license-number (string-ascii 30))
  (authorized-waste-types (list 20 (string-ascii 30)))
  (capacity-limit uint))

  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (> (len facility-name) u0) ERR-INVALID-INPUT)
    (asserts! (> capacity-limit u0) ERR-INVALID-INPUT)

    (map-set disposal-facilities location {
      facility-name: facility-name,
      license-number: license-number,
      authorized-waste-types: authorized-waste-types,
      capacity-limit: capacity-limit,
      current-inventory: u0,
      compliance-rating: u100,
      last-inspection: block-height
    })
    (ok true)
  )
)

(define-private (update-facility-inventory (location (string-ascii 100)) (quantity uint))
  (match (map-get? disposal-facilities location)
    facility-data
    (let ((new-inventory (+ (get current-inventory facility-data) quantity)))
      (map-set disposal-facilities location (merge facility-data {
        current-inventory: new-inventory
      }))
    )
    false
  )
)

;; Compliance and Regulation Functions
(define-public (set-waste-type-regulations
  (waste-type (string-ascii 30))
  (max-storage-time uint)
  (required-permits (list 5 (string-ascii 20)))
  (disposal-methods (list 5 (string-ascii 30)))
  (environmental-impact uint))

  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (> max-storage-time u0) ERR-INVALID-INPUT)
    (asserts! (<= environmental-impact u100) ERR-INVALID-INPUT)

    (map-set waste-type-regulations waste-type {
      max-storage-time: max-storage-time,
      required-permits: required-permits,
      disposal-methods: disposal-methods,
      environmental-impact: environmental-impact
    })
    (ok true)
  )
)

(define-public (update-compliance-score (waste-id uint))
  (let ((waste-data (unwrap! (map-get? hazardous-waste-items waste-id) ERR-WASTE-NOT-FOUND)))
    (asserts! (is-authorized-handler) ERR-NOT-AUTHORIZED)

    (let ((storage-time (- block-height (get generation-date waste-data)))
          (regulations (map-get? waste-type-regulations (get waste-type waste-data))))

      (let ((compliance-score (calculate-compliance-score storage-time regulations)))
        (map-set hazardous-waste-items waste-id (merge waste-data {
          compliance-score: compliance-score
        }))
        (ok compliance-score)
      )
    )
  )
)

(define-private (calculate-compliance-score (storage-time uint) (regulations (optional {max-storage-time: uint, required-permits: (list 5 (string-ascii 20)), disposal-methods: (list 5 (string-ascii 30)), environmental-impact: uint})))
  (match regulations
    reg-data
    (let ((time-penalty (if (> storage-time (get max-storage-time reg-data)) u30 u0))
          (base-score u100))
      (- base-score time-penalty)
    )
    u50  ;; Default score if no regulations found
  )
)

;; Read-only Functions
(define-read-only (get-waste-info (waste-id uint))
  (map-get? hazardous-waste-items waste-id)
)

(define-read-only (get-transfer-record (transfer-id uint))
  (map-get? transfer-records transfer-id)
)

(define-read-only (get-facility-info (location (string-ascii 100)))
  (map-get? disposal-facilities location)
)

(define-read-only (get-waste-regulations (waste-type (string-ascii 30)))
  (map-get? waste-type-regulations waste-type)
)

(define-read-only (get-total-hazardous-processed)
  (ok (var-get total-hazardous-processed))
)

(define-read-only (get-compliance-status (waste-id uint))
  (match (map-get? hazardous-waste-items waste-id)
    waste-data
    (ok {
      compliance-score: (get compliance-score waste-data),
      disposal-status: (get disposal-status waste-data),
      storage-time: (- block-height (get generation-date waste-data)),
      compliant: (>= (get compliance-score waste-data) u70)
    })
    ERR-WASTE-NOT-FOUND
  )
)

(define-read-only (trace-waste-chain (waste-id uint))
  (match (map-get? hazardous-waste-items waste-id)
    waste-data
    (ok {
      generator: (get generator waste-data),
      generation-date: (get generation-date waste-data),
      current-location: (get current-location waste-data),
      disposal-status: (get disposal-status waste-data)
    })
    ERR-WASTE-NOT-FOUND
  )
)
