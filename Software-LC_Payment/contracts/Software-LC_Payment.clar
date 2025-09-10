;; Software License Compliance and Payment Smart Contract
;; This contract manages software licenses, tracks usage, and handles automated payments

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-insufficient-funds (err u103))
(define-constant err-invalid-license (err u104))
(define-constant err-license-expired (err u105))
(define-constant err-usage-limit-exceeded (err u106))
(define-constant err-invalid-fee (err u107))
(define-constant err-transfer-failed (err u108))

;; Blocks per day approximation (144 blocks per day on Bitcoin)
(define-constant blocks-per-day u144)
(define-constant blocks-per-month (* blocks-per-day u30))
(define-constant blocks-per-year (* blocks-per-day u365))

;; Data Variables
(define-data-var next-license-id uint u1)
(define-data-var next-software-id uint u1)
(define-data-var platform-fee-percentage uint u5) ;; 5% platform fee
(define-data-var current-timestamp uint u0)

;; Data Maps

;; Software registry
(define-map software-registry
    { software-id: uint }
    {
        name: (string-ascii 100),
        developer: principal,
        version: (string-ascii 20),
        price-per-usage: uint,
        price-per-month: uint,
        price-per-year: uint,
        active: bool,
        created-at: uint
    }
)

;; License registry
(define-map licenses
    { license-id: uint }
    {
        software-id: uint,
        licensee: principal,
        license-type: (string-ascii 20), ;; "usage", "monthly", "yearly"
        max-usage: (optional uint),
        current-usage: uint,
        expiry-height: (optional uint),
        active: bool,
        created-at: uint,
        last-payment: uint
    }
)

;; Usage tracking
(define-map usage-logs
    { license-id: uint, usage-id: uint }
    {
        timestamp: uint,
        usage-count: uint,
        metadata: (string-ascii 200)
    }
)

;; User licenses mapping
(define-map user-licenses
    { user: principal, software-id: uint }
    { license-id: uint }
)

;; Software usage counters
(define-map software-usage-counters
    { license-id: uint }
    { next-usage-id: uint }
)

;; Revenue tracking
(define-map developer-revenue
    { developer: principal }
    { total-earned: uint, pending-withdrawal: uint }
)

;; Timestamp tracking for each transaction
(define-map transaction-timestamps
    { tx-id: uint }
    { timestamp: uint }
)

(define-data-var next-tx-id uint u1)

;; Public Functions

;; Update timestamp (called by users to set current time)
(define-public (update-timestamp (timestamp uint))
    (begin
        (var-set current-timestamp timestamp)
        (ok true)
    )
)

;; Get current timestamp with fallback
(define-private (get-current-time)
    (let ((stored-time (var-get current-timestamp)))
        (if (> stored-time u0)
            stored-time
            burn-block-height ;; fallback to burn-block-height if available
        )
    )
)

;; Register new software
(define-public (register-software 
    (name (string-ascii 100))
    (version (string-ascii 20))
    (price-per-usage uint)
    (price-per-month uint)
    (price-per-year uint))
    (let ((software-id (var-get next-software-id)))
        (map-set software-registry
            { software-id: software-id }
            {
                name: name,
                developer: tx-sender,
                version: version,
                price-per-usage: price-per-usage,
                price-per-month: price-per-month,
                price-per-year: price-per-year,
                active: true,
                created-at: (get-current-time)
            }
        )
        (var-set next-software-id (+ software-id u1))
        (ok software-id)
    )
)

;; Purchase usage-based license
(define-public (purchase-usage-license (software-id uint) (max-usage uint))
    (let (
        (software (unwrap! (map-get? software-registry { software-id: software-id }) err-not-found))
        (license-id (var-get next-license-id))
        (total-cost (* (get price-per-usage software) max-usage))
        (platform-fee (/ (* total-cost (var-get platform-fee-percentage)) u100))
        (developer-payment (- total-cost platform-fee))
    )
        (asserts! (get active software) err-invalid-license)
        (asserts! (> max-usage u0) err-invalid-license)
        (unwrap! (stx-transfer? total-cost tx-sender (as-contract tx-sender)) err-transfer-failed)
        
        ;; Create license
        (map-set licenses
            { license-id: license-id }
            {
                software-id: software-id,
                licensee: tx-sender,
                license-type: "usage",
                max-usage: (some max-usage),
                current-usage: u0,
                expiry-height: none,
                active: true,
                created-at: (get-current-time),
                last-payment: total-cost
            }
        )
        
        ;; Map user to license
        (map-set user-licenses
            { user: tx-sender, software-id: software-id }
            { license-id: license-id }
        )
        
        ;; Initialize usage counter
        (map-set software-usage-counters
            { license-id: license-id }
            { next-usage-id: u1 }
        )
        
        ;; Update developer revenue
        (update-developer-revenue (get developer software) developer-payment)
        
        (var-set next-license-id (+ license-id u1))
        (ok license-id)
    )
)

;; Purchase monthly license
(define-public (purchase-monthly-license (software-id uint))
    (let (
        (software (unwrap! (map-get? software-registry { software-id: software-id }) err-not-found))
        (license-id (var-get next-license-id))
        (total-cost (get price-per-month software))
        (platform-fee (/ (* total-cost (var-get platform-fee-percentage)) u100))
        (developer-payment (- total-cost platform-fee))
        (current-time (get-current-time))
        (expiry-time (+ current-time blocks-per-month))
    )
        (asserts! (get active software) err-invalid-license)
        (asserts! (> total-cost u0) err-invalid-license)
        (unwrap! (stx-transfer? total-cost tx-sender (as-contract tx-sender)) err-transfer-failed)
        
        ;; Create license
        (map-set licenses
            { license-id: license-id }
            {
                software-id: software-id,
                licensee: tx-sender,
                license-type: "monthly",
                max-usage: none,
                current-usage: u0,
                expiry-height: (some expiry-time),
                active: true,
                created-at: current-time,
                last-payment: total-cost
            }
        )
        
        ;; Map user to license
        (map-set user-licenses
            { user: tx-sender, software-id: software-id }
            { license-id: license-id }
        )
        
        ;; Initialize usage counter
        (map-set software-usage-counters
            { license-id: license-id }
            { next-usage-id: u1 }
        )
        
        ;; Update developer revenue
        (update-developer-revenue (get developer software) developer-payment)
        
        (var-set next-license-id (+ license-id u1))
        (ok license-id)
    )
)

;; Purchase yearly license
(define-public (purchase-yearly-license (software-id uint))
    (let (
        (software (unwrap! (map-get? software-registry { software-id: software-id }) err-not-found))
        (license-id (var-get next-license-id))
        (total-cost (get price-per-year software))
        (platform-fee (/ (* total-cost (var-get platform-fee-percentage)) u100))
        (developer-payment (- total-cost platform-fee))
        (current-time (get-current-time))
        (expiry-time (+ current-time blocks-per-year))
    )
        (asserts! (get active software) err-invalid-license)
        (asserts! (> total-cost u0) err-invalid-license)
        (unwrap! (stx-transfer? total-cost tx-sender (as-contract tx-sender)) err-transfer-failed)
        
        ;; Create license
        (map-set licenses
            { license-id: license-id }
            {
                software-id: software-id,
                licensee: tx-sender,
                license-type: "yearly",
                max-usage: none,
                current-usage: u0,
                expiry-height: (some expiry-time),
                active: true,
                created-at: current-time,
                last-payment: total-cost
            }
        )
        
        ;; Map user to license
        (map-set user-licenses
            { user: tx-sender, software-id: software-id }
            { license-id: license-id }
        )
        
        ;; Initialize usage counter
        (map-set software-usage-counters
            { license-id: license-id }
            { next-usage-id: u1 }
        )
        
        ;; Update developer revenue
        (update-developer-revenue (get developer software) developer-payment)
        
        (var-set next-license-id (+ license-id u1))
        (ok license-id)
    )
)

;; Record software usage
(define-public (record-usage (license-id uint) (usage-count uint) (metadata (string-ascii 200)))
    (let (
        (license (unwrap! (map-get? licenses { license-id: license-id }) err-not-found))
        (usage-counter (default-to { next-usage-id: u1 } 
            (map-get? software-usage-counters { license-id: license-id })))
        (usage-id (get next-usage-id usage-counter))
        (new-usage-total (+ (get current-usage license) usage-count))
        (current-time (get-current-time))
    )
        ;; Check if license belongs to sender
        (asserts! (is-eq (get licensee license) tx-sender) err-unauthorized)
        
        ;; Check if license is active
        (asserts! (get active license) err-invalid-license)
        
        ;; Check expiry for time-based licenses
        (match (get expiry-height license)
            expiry (asserts! (< current-time expiry) err-license-expired)
            true
        )
        
        ;; Check usage limits for usage-based licenses
        (match (get max-usage license)
            max-limit (asserts! (<= new-usage-total max-limit) err-usage-limit-exceeded)
            true
        )
        
        (asserts! (> usage-count u0) err-invalid-license)
        
        ;; Record usage
        (map-set usage-logs
            { license-id: license-id, usage-id: usage-id }
            {
                timestamp: current-time,
                usage-count: usage-count,
                metadata: metadata
            }
        )
        
        ;; Update license usage
        (map-set licenses
            { license-id: license-id }
            (merge license { current-usage: new-usage-total })
        )
        
        ;; Update usage counter
        (map-set software-usage-counters
            { license-id: license-id }
            { next-usage-id: (+ usage-id u1) }
        )
        
        (ok usage-id)
    )
)

;; Renew monthly license
(define-public (renew-monthly-license (license-id uint))
    (let (
        (license (unwrap! (map-get? licenses { license-id: license-id }) err-not-found))
        (software-id (get software-id license))
        (software (unwrap! (map-get? software-registry { software-id: software-id }) err-not-found))
        (total-cost (get price-per-month software))
        (platform-fee (/ (* total-cost (var-get platform-fee-percentage)) u100))
        (developer-payment (- total-cost platform-fee))
        (current-time (get-current-time))
        (new-expiry (+ current-time blocks-per-month))
    )
        (asserts! (is-eq (get licensee license) tx-sender) err-unauthorized)
        (asserts! (is-eq (get license-type license) "monthly") err-invalid-license)
        (unwrap! (stx-transfer? total-cost tx-sender (as-contract tx-sender)) err-transfer-failed)
        
        ;; Update license
        (map-set licenses
            { license-id: license-id }
            (merge license {
                expiry-height: (some new-expiry),
                active: true,
                last-payment: total-cost
            })
        )
        
        ;; Update developer revenue
        (update-developer-revenue (get developer software) developer-payment)
        
        (ok true)
    )
)

;; Renew yearly license
(define-public (renew-yearly-license (license-id uint))
    (let (
        (license (unwrap! (map-get? licenses { license-id: license-id }) err-not-found))
        (software-id (get software-id license))
        (software (unwrap! (map-get? software-registry { software-id: software-id }) err-not-found))
        (total-cost (get price-per-year software))
        (platform-fee (/ (* total-cost (var-get platform-fee-percentage)) u100))
        (developer-payment (- total-cost platform-fee))
        (current-time (get-current-time))
        (new-expiry (+ current-time blocks-per-year))
    )
        (asserts! (is-eq (get licensee license) tx-sender) err-unauthorized)
        (asserts! (is-eq (get license-type license) "yearly") err-invalid-license)
        (unwrap! (stx-transfer? total-cost tx-sender (as-contract tx-sender)) err-transfer-failed)
        
        ;; Update license
        (map-set licenses
            { license-id: license-id }
            (merge license {
                expiry-height: (some new-expiry),
                active: true,
                last-payment: total-cost
            })
        )
        
        ;; Update developer revenue
        (update-developer-revenue (get developer software) developer-payment)
        
        (ok true)
    )
)

;; Developer withdrawal
(define-public (withdraw-revenue)
    (let (
        (revenue (default-to { total-earned: u0, pending-withdrawal: u0 } 
            (map-get? developer-revenue { developer: tx-sender })))
        (withdrawal-amount (get pending-withdrawal revenue))
    )
        (asserts! (> withdrawal-amount u0) err-insufficient-funds)
        (unwrap! (as-contract (stx-transfer? withdrawal-amount tx-sender tx-sender)) err-transfer-failed)
        
        ;; Update revenue record
        (map-set developer-revenue
            { developer: tx-sender }
            (merge revenue { pending-withdrawal: u0 })
        )
        
        (ok withdrawal-amount)
    )
)

;; Deactivate software (developer only)
(define-public (deactivate-software (software-id uint))
    (let ((software (unwrap! (map-get? software-registry { software-id: software-id }) err-not-found)))
        (asserts! (is-eq (get developer software) tx-sender) err-unauthorized)
        (map-set software-registry
            { software-id: software-id }
            (merge software { active: false })
        )
        (ok true)
    )
)

;; Reactivate software (developer only)
(define-public (reactivate-software (software-id uint))
    (let ((software (unwrap! (map-get? software-registry { software-id: software-id }) err-not-found)))
        (asserts! (is-eq (get developer software) tx-sender) err-unauthorized)
        (map-set software-registry
            { software-id: software-id }
            (merge software { active: true })
        )
        (ok true)
    )
)

;; Update software pricing (developer only)
(define-public (update-software-pricing 
    (software-id uint)
    (price-per-usage uint)
    (price-per-month uint)
    (price-per-year uint))
    (let ((software (unwrap! (map-get? software-registry { software-id: software-id }) err-not-found)))
        (asserts! (is-eq (get developer software) tx-sender) err-unauthorized)
        (map-set software-registry
            { software-id: software-id }
            (merge software {
                price-per-usage: price-per-usage,
                price-per-month: price-per-month,
                price-per-year: price-per-year
            })
        )
        (ok true)
    )
)

;; Read-only functions

;; Get software details
(define-read-only (get-software (software-id uint))
    (map-get? software-registry { software-id: software-id })
)

;; Get license details
(define-read-only (get-license (license-id uint))
    (map-get? licenses { license-id: license-id })
)

;; Get user license for software
(define-read-only (get-user-license (user principal) (software-id uint))
    (match (map-get? user-licenses { user: user, software-id: software-id })
        license-map (map-get? licenses { license-id: (get license-id license-map) })
        none
    )
)

;; Get usage log
(define-read-only (get-usage-log (license-id uint) (usage-id uint))
    (map-get? usage-logs { license-id: license-id, usage-id: usage-id })
)

;; Get developer revenue
(define-read-only (get-developer-revenue (developer principal))
    (map-get? developer-revenue { developer: developer })
)

;; Check license validity
(define-read-only (is-license-valid (license-id uint))
    (match (map-get? licenses { license-id: license-id })
        license (and 
            (get active license)
            (match (get expiry-height license)
                expiry (< (get-current-time) expiry)
                true
            )
            (match (get max-usage license)
                max-limit (<= (get current-usage license) max-limit)
                true
            )
        )
        false
    )
)

;; Get current platform fee
(define-read-only (get-platform-fee)
    (var-get platform-fee-percentage)
)

;; Get total software count
(define-read-only (get-total-software-count)
    (- (var-get next-software-id) u1)
)

;; Get total license count
(define-read-only (get-total-license-count)
    (- (var-get next-license-id) u1)
)

;; Private functions

;; Update developer revenue
(define-private (update-developer-revenue (developer principal) (amount uint))
    (let (
        (current-revenue (default-to { total-earned: u0, pending-withdrawal: u0 } 
            (map-get? developer-revenue { developer: developer })))
    )
        (map-set developer-revenue
            { developer: developer }
            {
                total-earned: (+ (get total-earned current-revenue) amount),
                pending-withdrawal: (+ (get pending-withdrawal current-revenue) amount)
            }
        )
        true
    )
)

;; Admin functions (contract owner only)

;; Update platform fee
(define-public (set-platform-fee (new-fee uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (<= new-fee u20) err-invalid-fee) ;; Max 20% fee
        (var-set platform-fee-percentage new-fee)
        (ok true)
    )
)

;; Emergency pause software
(define-public (emergency-deactivate-software (software-id uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (match (map-get? software-registry { software-id: software-id })
            software (begin
                (map-set software-registry
                    { software-id: software-id }
                    (merge software { active: false })
                )
                (ok true)
            )
            err-not-found
        )
    )
)

;; Withdraw platform fees (contract owner only)
(define-public (withdraw-platform-fees (amount uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (unwrap! (as-contract (stx-transfer? amount tx-sender contract-owner)) err-transfer-failed)
        (ok amount)
    )
)