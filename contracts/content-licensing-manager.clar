;; Educational Content Licensing Manager
;; Manages educational content licensing with usage tracking and royalty distribution

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-not-authorized (err u100))
(define-constant err-content-not-found (err u101))
(define-constant err-invalid-price (err u102))
(define-constant err-insufficient-payment (err u103))
(define-constant err-creator-not-verified (err u104))
(define-constant err-license-expired (err u105))
(define-constant err-invalid-usage-limit (err u106))
(define-constant err-usage-limit-exceeded (err u107))
(define-constant err-content-already-exists (err u108))

;; Data Variables
(define-data-var next-content-id uint u1)
(define-data-var platform-fee-rate uint u250) ;; 2.5% in basis points
(define-data-var verification-fee uint u1000000) ;; 1 STX in microSTX

;; Data Maps
(define-map content-creators
  { creator: principal }
  {
    verified: bool,
    reputation-score: uint,
    total-content: uint,
    total-earnings: uint,
    verification-timestamp: uint
  }
)

(define-map educational-content
  { content-id: uint }
  {
    creator: principal,
    title: (string-ascii 200),
    description: (string-ascii 500),
    category: (string-ascii 50),
    license-price: uint,
    usage-limit: uint,
    royalty-rate: uint, ;; basis points (e.g., 1000 = 10%)
    content-hash: (buff 32),
    version: uint,
    created-at: uint,
    updated-at: uint,
    is-active: bool
  }
)

(define-map content-licenses
  { license-id: uint, licensee: principal }
  {
    content-id: uint,
    license-price: uint,
    usage-count: uint,
    max-usage: uint,
    expires-at: uint,
    purchased-at: uint,
    is-active: bool
  }
)

(define-map usage-analytics
  { content-id: uint, period: uint }
  {
    total-views: uint,
    unique-users: uint,
    total-earnings: uint,
    average-rating: uint,
    rating-count: uint
  }
)

(define-map creator-royalties
  { creator: principal, content-id: uint }
  {
    total-earned: uint,
    pending-withdrawal: uint,
    last-withdrawal: uint
  }
)

;; License ID counter
(define-data-var next-license-id uint u1)

;; Public Functions

;; Register as a content creator
(define-public (register-creator)
  (let ((creator tx-sender))
    (asserts! (is-none (map-get? content-creators { creator: creator })) err-content-already-exists)
    (map-set content-creators
      { creator: creator }
      {
        verified: false,
        reputation-score: u0,
        total-content: u0,
        total-earnings: u0,
        verification-timestamp: u0
      }
    )
    (ok true)
  )
)

;; Verify content creator (only contract owner)
(define-public (verify-creator (creator principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
    (match (map-get? content-creators { creator: creator })
      creator-data
      (begin
        (map-set content-creators
          { creator: creator }
          (merge creator-data { 
            verified: true,
            verification-timestamp: block-height
          })
        )
        (ok true)
      )
      err-content-not-found
    )
  )
)

;; Create educational content
(define-public (create-content 
  (title (string-ascii 200))
  (description (string-ascii 500))
  (category (string-ascii 50))
  (license-price uint)
  (usage-limit uint)
  (royalty-rate uint)
  (content-hash (buff 32))
)
  (let (
    (content-id (var-get next-content-id))
    (creator tx-sender)
  )
    (asserts! (> license-price u0) err-invalid-price)
    (asserts! (> usage-limit u0) err-invalid-usage-limit)
    (asserts! (<= royalty-rate u10000) err-invalid-price) ;; Max 100%
    
    (match (map-get? content-creators { creator: creator })
      creator-data
      (begin
        (asserts! (get verified creator-data) err-creator-not-verified)
        
        ;; Create content entry
        (map-set educational-content
          { content-id: content-id }
          {
            creator: creator,
            title: title,
            description: description,
            category: category,
            license-price: license-price,
            usage-limit: usage-limit,
            royalty-rate: royalty-rate,
            content-hash: content-hash,
            version: u1,
            created-at: block-height,
            updated-at: block-height,
            is-active: true
          }
        )
        
        ;; Initialize royalties tracking
        (map-set creator-royalties
          { creator: creator, content-id: content-id }
          {
            total-earned: u0,
            pending-withdrawal: u0,
            last-withdrawal: u0
          }
        )
        
        ;; Update creator stats
        (map-set content-creators
          { creator: creator }
          (merge creator-data { 
            total-content: (+ (get total-content creator-data) u1)
          })
        )
        
        ;; Increment content ID
        (var-set next-content-id (+ content-id u1))
        (ok content-id)
      )
      err-creator-not-verified
    )
  )
)

;; Purchase content license
(define-public (purchase-license (content-id uint) (usage-duration uint))
  (let (
    (licensee tx-sender)
    (license-id (var-get next-license-id))
  )
    (match (map-get? educational-content { content-id: content-id })
      content-data
      (begin
        (asserts! (get is-active content-data) err-content-not-found)
        
        (let (
          (license-cost (get license-price content-data))
          (platform-fee (/ (* license-cost (var-get platform-fee-rate)) u10000))
          (creator-payment (- license-cost platform-fee))
          (expires-at (+ block-height usage-duration))
        )
          ;; Transfer payment
          (try! (stx-transfer? license-cost licensee contract-owner))
          
          ;; Create license
          (map-set content-licenses
            { license-id: license-id, licensee: licensee }
            {
              content-id: content-id,
              license-price: license-cost,
              usage-count: u0,
              max-usage: (get usage-limit content-data),
              expires-at: expires-at,
              purchased-at: block-height,
              is-active: true
            }
          )
          
          ;; Update creator royalties
          (match (map-get? creator-royalties { creator: (get creator content-data), content-id: content-id })
            royalty-data
            (map-set creator-royalties
              { creator: (get creator content-data), content-id: content-id }
              (merge royalty-data {
                pending-withdrawal: (+ (get pending-withdrawal royalty-data) creator-payment)
              })
            )
            false ;; This shouldn't happen if content exists
          )
          
          ;; Update analytics
          (update-usage-analytics content-id u1 license-cost)
          
          ;; Increment license ID
          (var-set next-license-id (+ license-id u1))
          (ok license-id)
        )
      )
      err-content-not-found
    )
  )
)

;; Record content usage
(define-public (record-usage (license-id uint))
  (let ((user tx-sender))
    (match (map-get? content-licenses { license-id: license-id, licensee: user })
      license-data
      (begin
        (asserts! (get is-active license-data) err-license-expired)
        (asserts! (<= block-height (get expires-at license-data)) err-license-expired)
        (asserts! (< (get usage-count license-data) (get max-usage license-data)) err-usage-limit-exceeded)
        
        ;; Update usage count
        (map-set content-licenses
          { license-id: license-id, licensee: user }
          (merge license-data {
            usage-count: (+ (get usage-count license-data) u1)
          })
        )
        
        ;; Update analytics
        (update-usage-analytics (get content-id license-data) u1 u0)
        (ok true)
      )
      err-content-not-found
    )
  )
)

;; Update content (creator only)
(define-public (update-content 
  (content-id uint)
  (title (string-ascii 200))
  (description (string-ascii 500))
  (license-price uint)
)
  (let ((creator tx-sender))
    (match (map-get? educational-content { content-id: content-id })
      content-data
      (begin
        (asserts! (is-eq creator (get creator content-data)) err-not-authorized)
        (asserts! (> license-price u0) err-invalid-price)
        
        (map-set educational-content
          { content-id: content-id }
          (merge content-data {
            title: title,
            description: description,
            license-price: license-price,
            version: (+ (get version content-data) u1),
            updated-at: block-height
          })
        )
        (ok true)
      )
      err-content-not-found
    )
  )
)

;; Withdraw creator royalties
(define-public (withdraw-royalties (content-id uint))
  (let ((creator tx-sender))
    (match (map-get? creator-royalties { creator: creator, content-id: content-id })
      royalty-data
      (let ((withdrawal-amount (get pending-withdrawal royalty-data)))
        (asserts! (> withdrawal-amount u0) err-insufficient-payment)
        
        ;; Transfer royalties to creator
        (try! (as-contract (stx-transfer? withdrawal-amount tx-sender creator)))
        
        ;; Update royalty tracking
        (map-set creator-royalties
          { creator: creator, content-id: content-id }
          (merge royalty-data {
            total-earned: (+ (get total-earned royalty-data) withdrawal-amount),
            pending-withdrawal: u0,
            last-withdrawal: block-height
          })
        )
        
        (ok withdrawal-amount)
      )
      err-content-not-found
    )
  )
)

;; Private Functions

;; Update usage analytics
(define-private (update-usage-analytics (content-id uint) (view-count uint) (earnings uint))
  (let ((current-period (/ block-height u144))) ;; Roughly daily periods
    (match (map-get? usage-analytics { content-id: content-id, period: current-period })
      analytics-data
      (map-set usage-analytics
        { content-id: content-id, period: current-period }
        (merge analytics-data {
          total-views: (+ (get total-views analytics-data) view-count),
          unique-users: (+ (get unique-users analytics-data) u1),
          total-earnings: (+ (get total-earnings analytics-data) earnings)
        })
      )
      (map-set usage-analytics
        { content-id: content-id, period: current-period }
        {
          total-views: view-count,
          unique-users: u1,
          total-earnings: earnings,
          average-rating: u0,
          rating-count: u0
        }
      )
    )
    true
  )
)

;; Read-only Functions

;; Get content creator info
(define-read-only (get-creator-info (creator principal))
  (map-get? content-creators { creator: creator })
)

;; Get content details
(define-read-only (get-content-details (content-id uint))
  (map-get? educational-content { content-id: content-id })
)

;; Get license details
(define-read-only (get-license-details (license-id uint) (licensee principal))
  (map-get? content-licenses { license-id: license-id, licensee: licensee })
)

;; Get usage analytics
(define-read-only (get-usage-analytics (content-id uint) (period uint))
  (map-get? usage-analytics { content-id: content-id, period: period })
)

;; Get creator royalties
(define-read-only (get-creator-royalties (creator principal) (content-id uint))
  (map-get? creator-royalties { creator: creator, content-id: content-id })
)

;; Get platform settings
(define-read-only (get-platform-settings)
  {
    platform-fee-rate: (var-get platform-fee-rate),
    verification-fee: (var-get verification-fee),
    next-content-id: (var-get next-content-id),
    next-license-id: (var-get next-license-id)
  }
)
