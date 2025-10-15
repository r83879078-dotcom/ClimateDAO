;; Climate Governance Contract
;; Manages DAO membership, proposals, and voting for climate research funding

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_NOT_AUTHORIZED (err u100))
(define-constant ERR_NOT_MEMBER (err u101))
(define-constant ERR_PROPOSAL_NOT_FOUND (err u102))
(define-constant ERR_ALREADY_VOTED (err u103))
(define-constant ERR_VOTING_PERIOD_ENDED (err u104))
(define-constant ERR_PROPOSAL_NOT_ACTIVE (err u105))
(define-constant ERR_INSUFFICIENT_VOTES (err u106))
(define-constant ERR_ALREADY_MEMBER (err u107))
(define-constant ERR_INVALID_AMOUNT (err u108))
(define-constant ERR_PROPOSAL_ALREADY_EXECUTED (err u109))

;; Voting period in blocks (approximately 7 days)
(define-constant VOTING_PERIOD u1008)
(define-constant MIN_VOTES_FOR_EXECUTION u3)

;; Data Variables
(define-data-var next-proposal-id uint u1)
(define-data-var total-members uint u0)

;; Data Maps
;; Member information: principal -> member data
(define-map members principal {
    stake: uint,
    join-block: uint,
    vote-count: uint,
    is-active: bool
})

;; Proposal information: proposal-id -> proposal data
(define-map proposals uint {
    proposer: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    funding-amount: uint,
    recipient: principal,
    research-category: (string-ascii 50),
    start-block: uint,
    end-block: uint,
    yes-votes: uint,
    no-votes: uint,
    total-voting-power: uint,
    executed: bool,
    approved: bool
})

;; Vote tracking: (proposal-id, voter) -> vote data
(define-map votes {proposal-id: uint, voter: principal} {
    vote: bool, ;; true for yes, false for no
    voting-power: uint,
    block-height: uint
})

;; Member proposal count: principal -> uint
(define-map member-proposal-count principal uint)

;; Read-only functions
(define-read-only (get-member-info (member principal))
    (map-get? members member)
)

(define-read-only (get-proposal-info (proposal-id uint))
    (map-get? proposals proposal-id)
)

(define-read-only (get-vote-info (proposal-id uint) (voter principal))
    (map-get? votes {proposal-id: proposal-id, voter: voter})
)

(define-read-only (get-total-members)
    (var-get total-members)
)

(define-read-only (get-next-proposal-id)
    (var-get next-proposal-id)
)

(define-read-only (is-member (user principal))
    (match (map-get? members user)
        member (get is-active member)
        false
    )
)

(define-read-only (calculate-voting-power (member principal))
    (match (map-get? members member)
        member-data (get stake member-data)
        u0
    )
)

(define-read-only (get-proposal-status (proposal-id uint))
    (match (map-get? proposals proposal-id)
        proposal (some {
            active: (and (<= (get start-block proposal) burn-block-height) 
                        (>= (get end-block proposal) burn-block-height)
                        (not (get executed proposal))),
            ended: (> burn-block-height (get end-block proposal)),
            executed: (get executed proposal),
            approved: (get approved proposal),
            yes-votes: (get yes-votes proposal),
            no-votes: (get no-votes proposal)
        })
        none
    )
)

(define-read-only (has-voted (proposal-id uint) (voter principal))
    (is-some (map-get? votes {proposal-id: proposal-id, voter: voter}))
)

;; Public functions
;; Join DAO as a member with initial stake
(define-public (join-dao (initial-stake uint))
    (let (
        (caller tx-sender)
    )
        (asserts! (> initial-stake u0) ERR_INVALID_AMOUNT)
        (asserts! (is-none (map-get? members caller)) ERR_ALREADY_MEMBER)
        
        ;; Add member to the DAO
        (map-set members caller {
            stake: initial-stake,
            join-block: burn-block-height,
            vote-count: u0,
            is-active: true
        })
        
        ;; Update total member count
        (var-set total-members (+ (var-get total-members) u1))
        
        (print {action: "member-joined", member: caller, stake: initial-stake})
        (ok true)
    )
)

;; Increase member stake
(define-public (increase-stake (additional-stake uint))
    (let (
        (caller tx-sender)
        (current-data (unwrap! (map-get? members caller) ERR_NOT_MEMBER))
    )
        (asserts! (> additional-stake u0) ERR_INVALID_AMOUNT)
        (asserts! (get is-active current-data) ERR_NOT_MEMBER)
        
        (map-set members caller 
            (merge current-data {stake: (+ (get stake current-data) additional-stake)})
        )
        
        (print {action: "stake-increased", member: caller, additional: additional-stake})
        (ok true)
    )
)

;; Create a new research funding proposal
(define-public (create-proposal 
    (title (string-ascii 100))
    (description (string-ascii 500))
    (funding-amount uint)
    (recipient principal)
    (research-category (string-ascii 50))
)
    (let (
        (caller tx-sender)
        (proposal-id (var-get next-proposal-id))
        (member-data (unwrap! (map-get? members caller) ERR_NOT_MEMBER))
    )
        (asserts! (get is-active member-data) ERR_NOT_MEMBER)
        (asserts! (> funding-amount u0) ERR_INVALID_AMOUNT)
        
        ;; Create the proposal
        (map-set proposals proposal-id {
            proposer: caller,
            title: title,
            description: description,
            funding-amount: funding-amount,
            recipient: recipient,
            research-category: research-category,
            start-block: burn-block-height,
            end-block: (+ burn-block-height VOTING_PERIOD),
            yes-votes: u0,
            no-votes: u0,
            total-voting-power: u0,
            executed: false,
            approved: false
        })
        
        ;; Update proposal count for member
        (map-set member-proposal-count caller 
            (+ (default-to u0 (map-get? member-proposal-count caller)) u1)
        )
        
        ;; Increment proposal ID for next proposal
        (var-set next-proposal-id (+ proposal-id u1))
        
        (print {action: "proposal-created", id: proposal-id, proposer: caller, amount: funding-amount})
        (ok proposal-id)
    )
)

;; Vote on a proposal
(define-public (vote-on-proposal (proposal-id uint) (vote-yes bool))
    (let (
        (caller tx-sender)
        (member-data (unwrap! (map-get? members caller) ERR_NOT_MEMBER))
        (proposal (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND))
        (voting-power (get stake member-data))
    )
        (asserts! (get is-active member-data) ERR_NOT_MEMBER)
        (asserts! (is-none (map-get? votes {proposal-id: proposal-id, voter: caller})) ERR_ALREADY_VOTED)
        (asserts! (<= (get start-block proposal) burn-block-height) ERR_PROPOSAL_NOT_ACTIVE)
        (asserts! (>= (get end-block proposal) burn-block-height) ERR_VOTING_PERIOD_ENDED)
        (asserts! (not (get executed proposal)) ERR_PROPOSAL_ALREADY_EXECUTED)
        
        ;; Record the vote
        (map-set votes {proposal-id: proposal-id, voter: caller} {
            vote: vote-yes,
            voting-power: voting-power,
            block-height: burn-block-height
        })
        
        ;; Update proposal vote counts
        (map-set proposals proposal-id 
            (merge proposal {
                yes-votes: (if vote-yes (+ (get yes-votes proposal) voting-power) (get yes-votes proposal)),
                no-votes: (if vote-yes (get no-votes proposal) (+ (get no-votes proposal) voting-power)),
                total-voting-power: (+ (get total-voting-power proposal) voting-power)
            })
        )
        
        ;; Update member vote count
        (map-set members caller 
            (merge member-data {vote-count: (+ (get vote-count member-data) u1)})
        )
        
        (print {action: "vote-cast", proposal-id: proposal-id, voter: caller, vote: vote-yes, power: voting-power})
        (ok true)
    )
)

;; Execute a proposal after voting period ends
(define-public (execute-proposal (proposal-id uint))
    (let (
        (caller tx-sender)
        (proposal (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND))
    )
        (asserts! (> burn-block-height (get end-block proposal)) ERR_VOTING_PERIOD_ENDED)
        (asserts! (not (get executed proposal)) ERR_PROPOSAL_ALREADY_EXECUTED)
        
        (let (
            (yes-votes (get yes-votes proposal))
            (no-votes (get no-votes proposal))
            (total-power (get total-voting-power proposal))
            (approved (and (> yes-votes no-votes) 
                          (> total-power u0)))
        )
            ;; Mark proposal as executed and set approval status
            (map-set proposals proposal-id 
                (merge proposal {
                    executed: true,
                    approved: approved
                })
            )
            
            (print {
                action: "proposal-executed",
                id: proposal-id,
                approved: approved,
                yes-votes: yes-votes,
                no-votes: no-votes,
                executor: caller
            })
            
            (ok approved)
        )
    )
)

;; Get member's proposal count
(define-read-only (get-member-proposal-count (member principal))
    (default-to u0 (map-get? member-proposal-count member))
)

;; Check if proposal can be executed
(define-read-only (can-execute-proposal (proposal-id uint))
    (match (map-get? proposals proposal-id)
        proposal (and 
            (> burn-block-height (get end-block proposal))
            (not (get executed proposal))
        )
        false
    )
)

;; Get voting statistics
(define-read-only (get-voting-stats (proposal-id uint))
    (match (map-get? proposals proposal-id)
        proposal (some {
            yes-votes: (get yes-votes proposal),
            no-votes: (get no-votes proposal),
            total-voting-power: (get total-voting-power proposal),
            participation-rate: (if (> (var-get total-members) u0)
                                   (/ (* (get total-voting-power proposal) u100) 
                                      (var-get total-members))
                                   u0)
        })
        none
    )
)

;; Contract initialization
(begin
    (print "Climate Governance Contract deployed successfully")
)

;; title: climate-governance
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

