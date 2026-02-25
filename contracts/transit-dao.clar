;; TransitDAO - Shared Community Transportation System
;; A decentralized autonomous organization for managing shared community buses
;; with democratic governance, transparent funding, and usage tracking.

;; ====================
;; Constants & Errors
;; ====================

(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_NOT_AUTHORIZED (err u1001))
(define-constant ERR_MEMBER_NOT_FOUND (err u1002))
(define-constant ERR_MEMBER_ALREADY_EXISTS (err u1003))
(define-constant ERR_BUS_NOT_FOUND (err u1004))
(define-constant ERR_BUS_ALREADY_EXISTS (err u1005))
(define-constant ERR_PROPOSAL_NOT_FOUND (err u1006))
(define-constant ERR_PROPOSAL_ALREADY_VOTED (err u1007))
(define-constant ERR_PROPOSAL_EXPIRED (err u1008))
(define-constant ERR_INSUFFICIENT_FUNDS (err u1009))
(define-constant ERR_INVALID_AMOUNT (err u1010))
(define-constant ERR_BUS_IN_USE (err u1011))
(define-constant ERR_ROUTE_NOT_FOUND (err u1012))
(define-constant ERR_INVALID_PARAMETERS (err u1013))

;; Voting and operational constants
(define-constant VOTING_PERIOD u1440) ;; blocks (~10 days)
(define-constant MIN_CONTRIBUTION u1000000) ;; 1 STX minimum contribution
(define-constant MAX_BUS_CAPACITY u100)
(define-constant PROPOSAL_DEPOSIT u500000) ;; 0.5 STX to create proposal

;; ====================
;; Data Structures
;; ====================

;; Member information structure
(define-map members
    { member: principal }
    {
        registered-at: uint,
        voting-power: uint,
        total-usage: uint,
        total-contribution: uint,
        active: bool
    }
)

;; Bus fleet management
(define-map buses
    { bus-id: uint }
    {
        capacity: uint,
        route-id: uint,
        last-maintenance: uint,
        total-usage: uint,
        operational: bool,
        added-by: principal,
        created-at: uint
    }
)

;; Route information
(define-map routes
    { route-id: uint }
    {
        name: (string-ascii 50),
        start-location: (string-ascii 100),
        end-location: (string-ascii 100),
        distance: uint,
        estimated-time: uint,
        active: bool,
        created-by: principal,
        votes-for: uint,
        votes-against: uint
    }
)

;; Governance proposals
(define-map proposals
    { proposal-id: uint }
    {
        proposer: principal,
        title: (string-ascii 100),
        description: (string-ascii 500),
        proposal-type: (string-ascii 20), ;; "route", "bus", "funding", "governance"
        target-id: uint, ;; ID of the target (bus, route, etc.)
        amount: uint,
        votes-for: uint,
        votes-against: uint,
        start-block: uint,
        end-block: uint,
        executed: bool,
        passed: bool
    }
)

;; Voting records to prevent double voting
(define-map votes
    { proposal-id: uint, voter: principal }
    { vote: bool, block-height: uint }
)

;; Bus usage tracking
(define-map usage-log
    { user: principal, bus-id: uint, timestamp: uint }
    { duration: uint, route-id: uint }
)

;; ====================
;; Data Variables
;; ====================

(define-data-var next-proposal-id uint u1)
(define-data-var next-bus-id uint u1)
(define-data-var next-route-id uint u1)
(define-data-var total-members uint u0)
(define-data-var treasury-balance uint u0)
(define-data-var total-buses uint u0)
(define-data-var total-routes uint u0)

;; ====================
;; Member Management
;; ====================

;; Register as a DAO member
(define-public (register-member)
    (let (
        (member-exists (is-some (map-get? members { member: tx-sender })))
    )
        (if member-exists
            ERR_MEMBER_ALREADY_EXISTS
            (begin
                (map-set members
                    { member: tx-sender }
                    {
                        registered-at: stacks-block-height,
                        voting-power: u1,
                        total-usage: u0,
                        total-contribution: u0,
                        active: true
                    }
                )
                (var-set total-members (+ (var-get total-members) u1))
                (ok true)
            )
        )
    )
)

;; Contribute funds to the treasury
(define-public (contribute-funds (amount uint))
    (let (
        (member-data (unwrap! (map-get? members { member: tx-sender }) ERR_MEMBER_NOT_FOUND))
    )
        (if (< amount MIN_CONTRIBUTION)
            ERR_INVALID_AMOUNT
            (begin
                (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
                (map-set members
                    { member: tx-sender }
                    (merge member-data { total-contribution: (+ (get total-contribution member-data) amount) })
                )
                (var-set treasury-balance (+ (var-get treasury-balance) amount))
                (ok amount)
            )
        )
    )
)

;; ====================
;; Bus Fleet Management
;; ====================

;; Add a new bus to the fleet
(define-public (add-bus (capacity uint) (route-id uint))
    (let (
        (bus-id (var-get next-bus-id))
        (member-exists (is-some (map-get? members { member: tx-sender })))
    )
        (if (and member-exists (<= capacity MAX_BUS_CAPACITY) (> capacity u0))
            (begin
                (map-set buses
                    { bus-id: bus-id }
                    {
                        capacity: capacity,
                        route-id: route-id,
                        last-maintenance: stacks-block-height,
                        total-usage: u0,
                        operational: true,
                        added-by: tx-sender,
                        created-at: stacks-block-height
                    }
                )
                (var-set next-bus-id (+ bus-id u1))
                (var-set total-buses (+ (var-get total-buses) u1))
                (ok bus-id)
            )
            ERR_INVALID_PARAMETERS
        )
    )
)

;; Record bus usage
(define-public (use-bus (bus-id uint) (duration uint) (route-id uint))
    (let (
        (member-data (unwrap! (map-get? members { member: tx-sender }) ERR_MEMBER_NOT_FOUND))
        (bus-data (unwrap! (map-get? buses { bus-id: bus-id }) ERR_BUS_NOT_FOUND))
    )
        (if (get operational bus-data)
            (begin
                ;; Update bus usage
                (map-set buses
                    { bus-id: bus-id }
                    (merge bus-data { total-usage: (+ (get total-usage bus-data) u1) })
                )
                ;; Update member usage
                (map-set members
                    { member: tx-sender }
                    (merge member-data { total-usage: (+ (get total-usage member-data) u1) })
                )
                ;; Log the usage
                (map-set usage-log
                    { user: tx-sender, bus-id: bus-id, timestamp: stacks-block-height }
                    { duration: duration, route-id: route-id }
                )
                (ok true)
            )
            ERR_BUS_IN_USE
        )
    )
)

;; ====================
;; Route Management
;; ====================

;; Create a new route
(define-public (create-route (name (string-ascii 50)) (start-location (string-ascii 100)) 
                            (end-location (string-ascii 100)) (distance uint) (estimated-time uint))
    (let (
        (route-id (var-get next-route-id))
        (member-exists (is-some (map-get? members { member: tx-sender })))
    )
        (if (and member-exists (> distance u0) (> estimated-time u0))
            (begin
                (map-set routes
                    { route-id: route-id }
                    {
                        name: name,
                        start-location: start-location,
                        end-location: end-location,
                        distance: distance,
                        estimated-time: estimated-time,
                        active: false, ;; Requires voting to activate
                        created-by: tx-sender,
                        votes-for: u0,
                        votes-against: u0
                    }
                )
                (var-set next-route-id (+ route-id u1))
                (var-set total-routes (+ (var-get total-routes) u1))
                (ok route-id)
            )
            ERR_INVALID_PARAMETERS
        )
    )
)

;; ====================
;; Governance System
;; ====================

;; Create a new proposal
(define-public (create-proposal (title (string-ascii 100)) (description (string-ascii 500))
                               (proposal-type (string-ascii 20)) (target-id uint) (amount uint))
    (let (
        (proposal-id (var-get next-proposal-id))
        (member-exists (is-some (map-get? members { member: tx-sender })))
    )
        (if member-exists
            (begin
                ;; Collect proposal deposit
                (try! (stx-transfer? PROPOSAL_DEPOSIT tx-sender (as-contract tx-sender)))
                (map-set proposals
                    { proposal-id: proposal-id }
                    {
                        proposer: tx-sender,
                        title: title,
                        description: description,
                        proposal-type: proposal-type,
                        target-id: target-id,
                        amount: amount,
                        votes-for: u0,
                        votes-against: u0,
                        start-block: stacks-block-height,
                        end-block: (+ stacks-block-height VOTING_PERIOD),
                        executed: false,
                        passed: false
                    }
                )
                (var-set next-proposal-id (+ proposal-id u1))
                (ok proposal-id)
            )
            ERR_NOT_AUTHORIZED
        )
    )
)

;; Vote on a proposal
(define-public (vote-on-proposal (proposal-id uint) (vote-for bool))
    (let (
        (proposal-data (unwrap! (map-get? proposals { proposal-id: proposal-id }) ERR_PROPOSAL_NOT_FOUND))
        (member-data (unwrap! (map-get? members { member: tx-sender }) ERR_MEMBER_NOT_FOUND))
        (has-voted (is-some (map-get? votes { proposal-id: proposal-id, voter: tx-sender })))
    )
        (if (and (not has-voted) (<= stacks-block-height (get end-block proposal-data)) (get active member-data))
            (let (
                (voting-power (get voting-power member-data))
                (new-votes-for (if vote-for (+ (get votes-for proposal-data) voting-power) (get votes-for proposal-data)))
                (new-votes-against (if vote-for (get votes-against proposal-data) (+ (get votes-against proposal-data) voting-power)))
            )
                ;; Record the vote
                (map-set votes
                    { proposal-id: proposal-id, voter: tx-sender }
                    { vote: vote-for, block-height: stacks-block-height }
                )
                ;; Update proposal vote counts
                (map-set proposals
                    { proposal-id: proposal-id }
                    (merge proposal-data {
                        votes-for: new-votes-for,
                        votes-against: new-votes-against
                    })
                )
                (ok true)
            )
            (if has-voted ERR_PROPOSAL_ALREADY_VOTED ERR_PROPOSAL_EXPIRED)
        )
    )
)

;; Execute a passed proposal
(define-public (execute-proposal (proposal-id uint))
    (let (
        (proposal-data (unwrap! (map-get? proposals { proposal-id: proposal-id }) ERR_PROPOSAL_NOT_FOUND))
    )
        (if (and (> stacks-block-height (get end-block proposal-data))
                 (not (get executed proposal-data))
                 (> (get votes-for proposal-data) (get votes-against proposal-data)))
            (begin
                ;; Mark as executed and passed
                (map-set proposals
                    { proposal-id: proposal-id }
                    (merge proposal-data { executed: true, passed: true })
                )
                ;; Execute based on proposal type
                (if (is-eq (get proposal-type proposal-data) "route")
                    ;; Activate route
                    (match (map-get? routes { route-id: (get target-id proposal-data) })
                        route-data
                        (map-set routes 
                            { route-id: (get target-id proposal-data) }
                            (merge route-data { active: true })
                        )
                        false
                    )
                    true
                )
                (ok true)
            )
            ERR_NOT_AUTHORIZED
        )
    )
)

;; ====================
;; Read-Only Functions
;; ====================

;; Get member information
(define-read-only (get-member-info (member principal))
    (map-get? members { member: member })
)

;; Get bus information
(define-read-only (get-bus-info (bus-id uint))
    (map-get? buses { bus-id: bus-id })
)

;; Get route information
(define-read-only (get-route-info (route-id uint))
    (map-get? routes { route-id: route-id })
)

;; Get proposal details
(define-read-only (get-proposal-details (proposal-id uint))
    (map-get? proposals { proposal-id: proposal-id })
)

;; Get treasury balance
(define-read-only (get-treasury-balance)
    (var-get treasury-balance)
)

;; Get total members count
(define-read-only (get-total-members)
    (var-get total-members)
)

;; Get total buses count
(define-read-only (get-total-buses)
    (var-get total-buses)
)

;; Get total routes count
(define-read-only (get-total-routes)
    (var-get total-routes)
)

;; Get next proposal ID
(define-read-only (get-next-proposal-id)
    (var-get next-proposal-id)
)

;; Check if user has voted on proposal
(define-read-only (has-voted (proposal-id uint) (voter principal))
    (is-some (map-get? votes { proposal-id: proposal-id, voter: voter }))
)

;; Get usage log entry
(define-read-only (get-usage-log (user principal) (bus-id uint) (timestamp uint))
    (map-get? usage-log { user: user, bus-id: bus-id, timestamp: timestamp })
)

;; Check if proposal is active (within voting period)
(define-read-only (is-proposal-active (proposal-id uint))
    (match (map-get? proposals { proposal-id: proposal-id })
        proposal-data
        (<= stacks-block-height (get end-block proposal-data))
        false
    )
)

;; Get contract stats
(define-read-only (get-contract-stats)
    {
        total-members: (var-get total-members),
        total-buses: (var-get total-buses),
        total-routes: (var-get total-routes),
        treasury-balance: (var-get treasury-balance),
        next-proposal-id: (var-get next-proposal-id)
    }
)
