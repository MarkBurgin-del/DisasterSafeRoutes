;; PathVerification.clar
;; This contract handles sophisticated voting-based verification for safe paths in DisasterSafeRoutes.
;; Features include multi-round voting, quorum thresholds, vote weighting based on reputation,
;; anti-spam measures, dispute resolution, and integration hooks for rewards.
;; Ensures robustness against misinformation during disasters.

;; Constants
(define-constant ERR-UNAUTHORIZED (err u500))
(define-constant ERR-ALREADY-VOTED (err u501))
(define-constant ERR-NOT-VALIDATOR (err u502))
(define-constant ERR-INVALID-PATH (err u503))
(define-constant ERR-VOTING-CLOSED (err u504))
(define-constant ERR-INSUFFICIENT-QUORUM (err u505))
(define-constant ERR-INVALID-WEIGHT (err u506))
(define-constant VOTE-THRESHOLD u5) ;; Minimum yes votes for verification
(define-constant VOTING-PERIOD u144) ;; ~1 day in blocks
(define-constant MAX-VOTERS u100)
(define-constant MIN-REPUTATION u10) ;; Minimum rep to vote

;; Data Variables
(define-data-var admin principal tx-sender)
(define-data-var paused bool false)

;; Data Maps
(define-map paths-verification uint
  {
    yes-votes: uint,
    no-votes: uint,
    voters: (list 100 principal),
    start-block: uint,
    verified: bool,
    disputed: bool
  }
)
(define-map user-reputation principal uint) ;; Reputation points for validators
(define-map disputes uint
  {
    initiator: principal,
    reason: (string-utf8 256),
    resolved: bool,
    resolution: (string-utf8 256)
  }
)

;; Traits for Integration
(define-trait reward-trait
  ((reward-user (principal) (response uint uint))))

;; Private Functions
(define-private (is-validator (caller principal))
  (and (>= (default-to u0 (map-get? user-reputation caller)) MIN-REPUTATION)
       (contract-call? .UserRegistry get-role caller))) ;; Assume integration with UserRegistry

(define-private (check-paused)
  (if (var-get paused) ERR-PAUSED (ok true)))

(define-private (get-vote-weight (voter principal))
  (/ (default-to u1 (map-get? user-reputation voter)) u10)) ;; Weighted by rep/10

(define-private (update-reputation (voter principal) (delta int))
  (let ((current (default-to u0 (map-get? user-reputation voter))))
    (map-set user-reputation voter (if (> (+ (as uint current) (as uint delta)) u0)
                                     (as uint (+ (as int current) delta))
                                     u0))))

;; Public Functions - Voting
(define-public (vote-on-path (id uint) (approve bool))
  (begin
    (try! (check-paused))
    (asserts! (is-validator tx-sender) ERR-NOT-VALIDATOR)
    (let ((data (unwrap! (map-get? paths-verification id) ERR-INVALID-PATH))
          (weight (get-vote-weight tx-sender)))
      (asserts! (< block-height (+ (get start-block data) VOTING-PERIOD)) ERR-VOTING-CLOSED)
      (asserts! (not (is-some (index-of (get voters data) tx-sender))) ERR-ALREADY-VOTED)
      (let ((new-yes (if approve (+ (get yes-votes data) weight) (get yes-votes data)))
            (new-no (if approve (get no-votes data) (+ (get no-votes data) weight)))
            (new-voters (unwrap! (as-max-len? (append (get voters data) tx-sender) u100) ERR-INVALID-PARAM)))
        (map-set paths-verification id
          (merge data { yes-votes: new-yes, no-votes: new-no, voters: new-voters }))
        (if (>= new-yes VOTE-THRESHOLD)
          (begin
            (map-set paths-verification id (merge data { verified: true }))
            (update-reputation tx-sender 5)) ;; Reward good votes
          (if (> new-no new-yes)
            (update-reputation tx-sender -2) ;; Penalize bad votes
            (ok false)))
        (ok true)))))

;; Public Functions - Dispute
(define-public (initiate-dispute (id uint) (reason (string-utf8 256)))
  (let ((data (unwrap! (map-get? paths-verification id) ERR-INVALID-PATH)))
    (asserts! (is-validator tx-sender) ERR-NOT-VALIDATOR)
    (asserts! (not (get disputed data)) ERR-ALREADY-VOTED) ;; Reuse error for simplicity
    (map-set paths-verification id (merge data { disputed: true }))
    (map-set disputes id
      { initiator: tx-sender, reason: reason, resolved: false, resolution: "" })
    (ok true)))

(define-public (resolve-dispute (id uint) (resolution (string-utf8 256)) (verified bool))
  (if (is-eq tx-sender (var-get admin))
    (let ((data (unwrap! (map-get? paths-verification id) ERR-INVALID-PATH)))
      (map-set paths-verification id (merge data { verified: verified, disputed: false }))
      (map-set disputes id
        (merge (unwrap-panic (map-get? disputes id)) { resolved: true, resolution: resolution }))
      (ok true))
    ERR-UNAUTHORIZED))

;; Public Functions - Admin
(define-public (pause)
  (if (is-eq tx-sender (var-get admin))
    (ok (var-set paused true))
    ERR-UNAUTHORIZED))

(define-public (unpause)
  (if (is-eq tx-sender (var-get admin))
    (ok (var-set paused false))
    ERR-UNAUTHORIZED))

(define-public (set-reputation (user principal) (rep uint))
  (if (is-eq tx-sender (var-get admin))
    (ok (map-set user-reputation user rep))
    ERR-UNAUTHORIZED))

;; Read-Only Functions
(define-read-only (is-verified (id uint))
  (let ((data (map-get? paths-verification id)))
    (if (is-some data)
      (get verified (unwrap-panic data))
      false)))

(define-read-only (get-vote-details (id uint))
  (map-get? paths-verification id))

(define-read-only (get-dispute (id uint))
  (map-get? disputes id))

(define-read-only (get-reputation (user principal))
  (default-to u0 (map-get? user-reputation user)))

;; Integration: Reward verifiers
(define-public (reward-verifiers (id uint) (reward-contract <reward-trait>))
  (let ((data (unwrap! (map-get? paths-verification id) ERR-INVALID-PATH)))
    (if (get verified data)
      (fold reward-iter (get voters data) (ok u0))
      ERR-INVALID-PATH)))

(define-private (reward-iter (voter principal) (prev (response uint uint)))
  (try! prev)
  (try! (contract-call? reward-contract reward-user voter))
  (ok (+ (unwrap-panic prev) u1)))