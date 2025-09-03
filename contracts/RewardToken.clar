;; RewardToken.clar
;; This contract implements a sophisticated SIP-10 compliant fungible token (DSR) for the DisasterSafeRoutes project.
;; It includes advanced features like admin controls, pausing, minter roles, mint records with metadata,
;; transfer restrictions during disasters, and revenue sharing hooks for future integrations.
;; Designed to incentivize accurate path submissions and verifications during disasters.

;; Constants
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-PAUSED (err u101))
(define-constant ERR-INVALID-AMOUNT (err u102))
(define-constant ERR-INVALID-RECIPIENT (err u103))
(define-constant ERR-INVALID-MINTER (err u104))
(define-constant ERR-ALREADY-REGISTERED (err u105))
(define-constant ERR-METADATA-TOO-LONG (err u106))
(define-constant ERR-TRANSFER-RESTRICTED (err u107))
(define-constant ERR-INVALID-PARAM (err u108))
(define-constant MAX-METADATA-LEN u500)
(define-constant MAX-MINTERS u50)
(define-constant INITIAL-SUPPLY u100000000) ;; 100M initial supply, can be minted progressively

;; Fungible Token Definition (SIP-10)
(define-fungible-token dsr u1000000000) ;; Max supply 1B for scalability

;; Data Variables
(define-data-var contract-owner principal tx-sender)
(define-data-var paused bool false)
(define-data-var total-supply uint u0)
(define-data-var mint-counter uint u0)
(define-data-var transfer-restricted bool false) ;; Restrict transfers during active disasters

;; Data Maps
(define-map balances principal uint)
(define-map minters principal bool)
(define-map mint-records uint
  {
    amount: uint,
    recipient: principal,
    metadata: (string-utf8 500),
    timestamp: uint
  }
)
(define-map allowances { owner: principal, spender: principal } uint)
(define-map revenue-shares principal uint) ;; Percentage shares for revenue distribution (0-10000 basis points)

;; Private Functions
(define-private (is-owner (caller principal))
  (is-eq caller (var-get contract-owner)))

(define-private (is-minter (caller principal))
  (default-to false (map-get? minters caller)))

(define-private (check-paused)
  (if (var-get paused) ERR-PAUSED (ok true)))

(define-private (check-transfer-restricted)
  (if (var-get transfer-restricted) ERR-TRANSFER-RESTRICTED (ok true)))

(define-private (update-balance (account principal) (amount uint) (add bool))
  (let ((current (default-to u0 (map-get? balances account))))
    (if add
      (map-set balances account (+ current amount))
      (if (>= current amount)
        (map-set balances account (- current amount))
        false))
    true))

;; Public Functions - Admin Controls
(define-public (set-owner (new-owner principal))
  (if (is-owner tx-sender)
    (ok (var-set contract-owner new-owner))
    ERR-UNAUTHORIZED))

(define-public (pause)
  (if (is-owner tx-sender)
    (ok (var-set paused true))
    ERR-UNAUTHORIZED))

(define-public (unpause)
  (if (is-owner tx-sender)
    (ok (var-set paused false))
    ERR-UNAUTHORIZED))

(define-public (toggle-transfer-restriction (restricted bool))
  (if (is-owner tx-sender)
    (ok (var-set transfer-restricted restricted))
    ERR-UNAUTHORIZED))

(define-public (add-minter (minter principal))
  (if (is-owner tx-sender)
    (if (is-minter minter)
      ERR-ALREADY-REGISTERED
      (ok (map-set minters minter true)))
    ERR-UNAUTHORIZED))

(define-public (remove-minter (minter principal))
  (if (is-owner tx-sender)
    (ok (map-set minters minter false))
    ERR-UNAUTHORIZED))

;; Public Functions - Minting
(define-public (mint (amount uint) (recipient principal) (metadata (string-utf8 500)))
  (begin
    (try! (check-paused))
    (asserts! (is-minter tx-sender) ERR-INVALID-MINTER)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (not (is-eq recipient 'SP000000000000000000002Q6VF78)) ERR-INVALID-RECIPIENT) ;; Example invalid recipient
    (asserts! (<= (len metadata) MAX-METADATA-LEN) ERR-METADATA-TOO-LONG)
    (try! (ft-mint? dsr amount recipient))
    (let ((id (var-get mint-counter)))
      (map-set mint-records id
        {
          amount: amount,
          recipient: recipient,
          metadata: metadata,
          timestamp: block-height
        })
      (var-set mint-counter (+ id u1))
      (var-set total-supply (+ (var-get total-supply) amount))
      (ok id))))

;; Public Functions - Burning
(define-public (burn (amount uint))
  (begin
    (try! (check-paused))
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (let ((balance (ft-get-balance dsr tx-sender)))
      (asserts! (>= balance amount) ERR-INVALID-AMOUNT)
      (try! (ft-burn? dsr amount tx-sender))
      (var-set total-supply (- (var-get total-supply) amount))
      (ok true))))

;; Public Functions - Transfers (SIP-10)
(define-public (transfer (amount uint) (sender principal) (recipient principal))
  (begin
    (try! (check-paused))
    (try! (check-transfer-restricted))
    (asserts! (is-eq tx-sender sender) ERR-UNAUTHORIZED)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (try! (ft-transfer? dsr amount sender recipient))
    (ok true)))

(define-public (transfer-many (transfers (list 100 {amount: uint, sender: principal, recipient: principal})))
  (fold transfer-iter transfers (ok true)))

(define-private (transfer-iter (entry {amount: uint, sender: principal, recipient: principal}) (prev (response bool uint)))
  (try! prev)
  (transfer (get amount entry) (get sender entry) (get recipient entry)))

;; Allowances for approved spending
(define-public (approve (spender principal) (amount uint))
  (ok (map-set allowances {owner: tx-sender, spender: spender} amount)))

(define-public (transfer-from (owner principal) (recipient principal) (amount uint))
  (let ((allowance (default-to u0 (map-get? allowances {owner: owner, spender: tx-sender}))))
    (try! (check-paused))
    (try! (check-transfer-restricted))
    (asserts! (>= allowance amount) ERR-INVALID-AMOUNT)
    (map-set allowances {owner: owner, spender: tx-sender} (- allowance amount))
    (try! (ft-transfer? dsr amount owner recipient))
    (ok true)))

;; Read-Only Functions (SIP-10)
(define-read-only (get-name)
  (ok "DisasterSafeRouteToken"))

(define-read-only (get-symbol)
  (ok "DSR"))

(define-read-only (get-decimals)
  (ok u6))

(define-read-only (get-balance (account principal))
  (ok (ft-get-balance dsr account)))

(define-read-only (get-total-supply)
  (ok (var-get total-supply)))

(define-read-only (get-token-uri)
  (ok none))

(define-read-only (get-mint-record (id uint))
  (map-get? mint-records id))

(define-read-only (is-minter-read (account principal))
  (is-minter account))

(define-read-only (is-paused)
  (var-get paused))

(define-read-only (get-owner)
  (ok (var-get contract-owner)))

(define-read-only (get-allowance (owner principal) (spender principal))
  (ok (default-to u0 (map-get? allowances {owner: owner, spender: spender}))))

;; Additional Features: Revenue Sharing
(define-public (set-revenue-share (participant principal) (percentage uint))
  (if (is-owner tx-sender)
    (if (<= percentage u10000) ;; Basis points
      (ok (map-set revenue-shares participant percentage))
      ERR-INVALID-PARAM)
    ERR-UNAUTHORIZED))

(define-read-only (get-revenue-share (participant principal))
  (default-to u0 (map-get? revenue-shares participant)))

;; Hooks for integration with other contracts (e.g., reward distribution)
(define-public (distribute-rewards (total-reward uint) (participants (list 10 principal)))
  (fold distribute-iter participants (ok u0)))

(define-private (distribute-iter (participant principal) (prev (response uint uint)))
  (let ((share (get-revenue-share participant))
        (amount (/ (* total-reward share) u10000)))
    (try! prev)
    (try! (ft-transfer? dsr amount tx-sender participant))
    (ok (+ (unwrap-panic prev) amount))))

;; Post-Conditions Example (for security)
;; (as-contract (post-condition (ok true) (ft-get-balance dsr recipient) (+ old-balance amount))) ;; Example, add in calls as needed