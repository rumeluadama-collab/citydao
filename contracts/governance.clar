;; title: governance
;; version: 1.0.0
;; summary: CityDAO Governance Contract - Democratic decision making for smart cities
;; description: This contract manages citizen registration, proposal creation, voting, and execution for collective urban governance

;; traits
;;

;; token definitions
;;

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_NOT_CITIZEN (err u101))
(define-constant ERR_ALREADY_CITIZEN (err u102))
(define-constant ERR_PROPOSAL_NOT_FOUND (err u103))
(define-constant ERR_PROPOSAL_ENDED (err u104))
(define-constant ERR_PROPOSAL_ACTIVE (err u105))
(define-constant ERR_ALREADY_VOTED (err u106))
(define-constant ERR_INSUFFICIENT_QUORUM (err u107))
(define-constant ERR_PROPOSAL_FAILED (err u108))
(define-constant ERR_EXECUTION_FAILED (err u109))
(define-constant ERR_INVALID_PROPOSAL_TYPE (err u110))

;; Governance parameters
(define-constant VOTING_PERIOD u1008) ;; ~7 days in blocks (144 blocks/day)
(define-constant EXECUTION_DELAY u288) ;; ~2 days in blocks
(define-constant MIN_PROPOSAL_THRESHOLD u1000) ;; Minimum voting power to create proposal
(define-constant QUORUM_PERCENTAGE u25) ;; 25% participation required

;; Proposal types
(define-constant PROPOSAL_TYPE_GENERAL u1)
(define-constant PROPOSAL_TYPE_BUDGET u2)
(define-constant PROPOSAL_TYPE_INFRASTRUCTURE u3)
(define-constant PROPOSAL_TYPE_EMERGENCY u4)

;; data vars
(define-data-var proposal-counter uint u0)
(define-data-var total-citizens uint u0)
(define-data-var total-voting-power uint u0)

;; data maps

;; Citizen registry with voting power
(define-map citizens
    principal
    {
        is-active: bool,
        voting-power: uint,
        registration-height: uint
    }
)

;; Proposal data structure
(define-map proposals
    uint
    {
        title: (string-ascii 100),
        description: (string-ascii 500),
        proposer: principal,
        proposal-type: uint,
        start-height: uint,
        end-height: uint,
        execution-height: uint,
        votes-for: uint,
        votes-against: uint,
        total-voters: uint,
        executed: bool,
        passed: bool
    }
)

;; Track individual votes
(define-map proposal-votes
    { proposal-id: uint, voter: principal }
    {
        vote: bool, ;; true for yes, false for no
        voting-power: uint,
        vote-height: uint
    }
)

;; Citizen voting history
(define-map citizen-vote-history
    principal
    { proposals-voted: uint, last-vote-height: uint }
)

;; public functions

;; Register as a citizen
(define-public (register-citizen (initial-voting-power uint))
    (let
        (
            (sender tx-sender)
            (current-height stacks-block-height)
        )
        (asserts! (is-none (map-get? citizens sender)) ERR_ALREADY_CITIZEN)
        (asserts! (> initial-voting-power u0) (err u111))
        
        (map-set citizens sender {
            is-active: true,
            voting-power: initial-voting-power,
            registration-height: current-height
        })
        
        (var-set total-citizens (+ (var-get total-citizens) u1))
        (var-set total-voting-power (+ (var-get total-voting-power) initial-voting-power))
        
        (ok sender)
    )
)

;; Create a new governance proposal
(define-public (create-proposal 
    (title (string-ascii 100)) 
    (description (string-ascii 500)) 
    (proposal-type uint)
    )
    (let
        (
            (sender tx-sender)
            (current-height stacks-block-height)
            (citizen-data (unwrap! (map-get? citizens sender) ERR_NOT_CITIZEN))
            (new-proposal-id (+ (var-get proposal-counter) u1))
            (end-height (+ current-height VOTING_PERIOD))
            (execution-height (+ end-height EXECUTION_DELAY))
        )
        (asserts! (get is-active citizen-data) ERR_NOT_CITIZEN)
        (asserts! (>= (get voting-power citizen-data) MIN_PROPOSAL_THRESHOLD) ERR_UNAUTHORIZED)
        (asserts! (and (>= proposal-type PROPOSAL_TYPE_GENERAL) (<= proposal-type PROPOSAL_TYPE_EMERGENCY)) ERR_INVALID_PROPOSAL_TYPE)
        
        (map-set proposals new-proposal-id {
            title: title,
            description: description,
            proposer: sender,
            proposal-type: proposal-type,
            start-height: current-height,
            end-height: end-height,
            execution-height: execution-height,
            votes-for: u0,
            votes-against: u0,
            total-voters: u0,
            executed: false,
            passed: false
        })
        
        (var-set proposal-counter new-proposal-id)
        
        (ok new-proposal-id)
    )
)

;; Vote on a proposal
(define-public (vote-on-proposal (proposal-id uint) (vote bool))
    (let
        (
            (sender tx-sender)
            (current-height stacks-block-height)
            (citizen-data (unwrap! (map-get? citizens sender) ERR_NOT_CITIZEN))
            (proposal-data (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND))
            (voting-power (get voting-power citizen-data))
        )
        (asserts! (get is-active citizen-data) ERR_NOT_CITIZEN)
        (asserts! (< current-height (get end-height proposal-data)) ERR_PROPOSAL_ENDED)
        (asserts! (is-none (map-get? proposal-votes { proposal-id: proposal-id, voter: sender })) ERR_ALREADY_VOTED)
        
        ;; Record the vote
        (map-set proposal-votes
            { proposal-id: proposal-id, voter: sender }
            {
                vote: vote,
                voting-power: voting-power,
                vote-height: current-height
            }
        )
        
        ;; Update proposal vote counts
        (if vote
            (map-set proposals proposal-id
                (merge proposal-data {
                    votes-for: (+ (get votes-for proposal-data) voting-power),
                    total-voters: (+ (get total-voters proposal-data) u1)
                })
            )
            (map-set proposals proposal-id
                (merge proposal-data {
                    votes-against: (+ (get votes-against proposal-data) voting-power),
                    total-voters: (+ (get total-voters proposal-data) u1)
                })
            )
        )
        
        ;; Update citizen vote history
        (let
            ((vote-history (default-to { proposals-voted: u0, last-vote-height: u0 } 
                (map-get? citizen-vote-history sender))))
            (map-set citizen-vote-history sender {
                proposals-voted: (+ (get proposals-voted vote-history) u1),
                last-vote-height: current-height
            })
        )
        
        (ok true)
    )
)

;; Execute a passed proposal
(define-public (execute-proposal (proposal-id uint))
    (let
        (
            (current-height stacks-block-height)
            (proposal-data (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND))
            (total-votes (+ (get votes-for proposal-data) (get votes-against proposal-data)))
            (required-quorum (/ (* (var-get total-voting-power) QUORUM_PERCENTAGE) u100))
        )
        (asserts! (>= current-height (get execution-height proposal-data)) ERR_PROPOSAL_ACTIVE)
        (asserts! (not (get executed proposal-data)) ERR_EXECUTION_FAILED)
        (asserts! (>= total-votes required-quorum) ERR_INSUFFICIENT_QUORUM)
        (asserts! (> (get votes-for proposal-data) (get votes-against proposal-data)) ERR_PROPOSAL_FAILED)
        
        ;; Mark proposal as executed and passed
        (map-set proposals proposal-id
            (merge proposal-data {
                executed: true,
                passed: true
            })
        )
        
        (ok true)
    )
)

;; Update citizen voting power (admin function)
(define-public (update-voting-power (citizen principal) (new-power uint))
    (let
        (
            (sender tx-sender)
            (citizen-data (unwrap! (map-get? citizens citizen) ERR_NOT_CITIZEN))
            (old-power (get voting-power citizen-data))
        )
        (asserts! (is-eq sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (get is-active citizen-data) ERR_NOT_CITIZEN)
        (asserts! (> new-power u0) (err u112))
        
        (map-set citizens citizen
            (merge citizen-data { voting-power: new-power })
        )
        
        ;; Update total voting power
        (var-set total-voting-power 
            (+ (- (var-get total-voting-power) old-power) new-power)
        )
        
        (ok true)
    )
)

;; Deactivate a citizen (admin function)
(define-public (deactivate-citizen (citizen principal))
    (let
        (
            (sender tx-sender)
            (citizen-data (unwrap! (map-get? citizens citizen) ERR_NOT_CITIZEN))
        )
        (asserts! (is-eq sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (get is-active citizen-data) ERR_NOT_CITIZEN)
        
        (map-set citizens citizen
            (merge citizen-data { is-active: false })
        )
        
        ;; Update counters
        (var-set total-citizens (- (var-get total-citizens) u1))
        (var-set total-voting-power 
            (- (var-get total-voting-power) (get voting-power citizen-data))
        )
        
        (ok true)
    )
)

;; read only functions

;; Get citizen information
(define-read-only (get-citizen-info (citizen principal))
    (map-get? citizens citizen)
)

;; Get proposal information
(define-read-only (get-proposal-info (proposal-id uint))
    (map-get? proposals proposal-id)
)

;; Get vote information
(define-read-only (get-vote-info (proposal-id uint) (voter principal))
    (map-get? proposal-votes { proposal-id: proposal-id, voter: voter })
)

;; Check if proposal can be executed
(define-read-only (can-execute-proposal (proposal-id uint))
    (match (map-get? proposals proposal-id)
        proposal-data
        (let
            (
                (current-height stacks-block-height)
                (total-votes (+ (get votes-for proposal-data) (get votes-against proposal-data)))
                (required-quorum (/ (* (var-get total-voting-power) QUORUM_PERCENTAGE) u100))
            )
            (and
                (>= current-height (get execution-height proposal-data))
                (not (get executed proposal-data))
                (>= total-votes required-quorum)
                (> (get votes-for proposal-data) (get votes-against proposal-data))
            )
        )
        false
    )
)

;; Get governance statistics
(define-read-only (get-governance-stats)
    {
        total-citizens: (var-get total-citizens),
        total-voting-power: (var-get total-voting-power),
        total-proposals: (var-get proposal-counter),
        voting-period: VOTING_PERIOD,
        execution-delay: EXECUTION_DELAY,
        min-proposal-threshold: MIN_PROPOSAL_THRESHOLD,
        quorum-percentage: QUORUM_PERCENTAGE
    }
)

;; Get citizen vote history
(define-read-only (get-citizen-vote-history (citizen principal))
    (map-get? citizen-vote-history citizen)
)

;; Check if address is registered citizen
(define-read-only (is-citizen (address principal))
    (match (map-get? citizens address)
        citizen-data (get is-active citizen-data)
        false
    )
)

;; Calculate current proposal results
(define-read-only (get-proposal-results (proposal-id uint))
    (match (map-get? proposals proposal-id)
        proposal-data
        (let
            (
                (total-votes (+ (get votes-for proposal-data) (get votes-against proposal-data)))
                (required-quorum (/ (* (var-get total-voting-power) QUORUM_PERCENTAGE) u100))
                (participation-rate (if (> (var-get total-voting-power) u0)
                    (/ (* total-votes u100) (var-get total-voting-power))
                    u0
                ))
            )
            (some {
                votes-for: (get votes-for proposal-data),
                votes-against: (get votes-against proposal-data),
                total-voters: (get total-voters proposal-data),
                participation-rate: participation-rate,
                quorum-met: (>= total-votes required-quorum),
                currently-passing: (> (get votes-for proposal-data) (get votes-against proposal-data))
            })
        )
        none
    )
)

;; private functions
;;
