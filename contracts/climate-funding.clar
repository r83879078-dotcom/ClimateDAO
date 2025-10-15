;; Climate Funding Contract
;; Manages research grants, milestones, and fund distribution for climate research

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_NOT_AUTHORIZED (err u200))
(define-constant ERR_GRANT_NOT_FOUND (err u201))
(define-constant ERR_INVALID_AMOUNT (err u202))
(define-constant ERR_INSUFFICIENT_FUNDS (err u203))
(define-constant ERR_MILESTONE_NOT_FOUND (err u204))
(define-constant ERR_MILESTONE_ALREADY_SUBMITTED (err u205))
(define-constant ERR_MILESTONE_NOT_APPROVED (err u206))
(define-constant ERR_GRANT_ALREADY_EXISTS (err u207))
(define-constant ERR_INVALID_MILESTONE_COUNT (err u208))
(define-constant ERR_GRANT_COMPLETED (err u209))
(define-constant ERR_MILESTONE_ALREADY_APPROVED (err u210))
(define-constant ERR_FUNDS_ALREADY_RELEASED (err u211))
(define-constant ERR_NOT_RESEARCHER (err u212))

;; Maximum milestones per grant
(define-constant MAX_MILESTONES u10)
(define-constant MIN_MILESTONE_FUNDING u100)

;; Data Variables
(define-data-var next-grant-id uint u1)
(define-data-var next-milestone-id uint u1)
(define-data-var total-grants uint u0)
(define-data-var total-funds-distributed uint u0)

;; Data Maps
;; Grant information: grant-id -> grant data
(define-map grants uint {
    proposal-id: uint,
    researcher: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    total-funding: uint,
    funds-released: uint,
    research-category: (string-ascii 50),
    creation-block: uint,
    status: (string-ascii 20), ;; "active", "completed", "cancelled"
    milestone-count: uint,
    completed-milestones: uint
})

;; Milestone information: milestone-id -> milestone data
(define-map milestones uint {
    grant-id: uint,
    milestone-number: uint,
    title: (string-ascii 100),
    description: (string-ascii 300),
    funding-amount: uint,
    due-block: uint,
    submitted: bool,
    approved: bool,
    submission-block: uint,
    approval-block: uint,
    evidence: (string-ascii 200)
})

;; Grant milestone mapping: (grant-id, milestone-number) -> milestone-id
(define-map grant-milestones {grant-id: uint, milestone-number: uint} uint)

;; Research progress tracking: grant-id -> progress data
(define-map research-progress uint {
    start-date: uint,
    expected-completion: uint,
    actual-completion: (optional uint),
    progress-percentage: uint,
    last-update: uint,
    research-outputs: uint
})

;; Researcher grants: researcher -> list of grant-ids
(define-map researcher-grants principal (list 50 uint))

;; Fund releases: (grant-id, milestone-number) -> release info
(define-map fund-releases {grant-id: uint, milestone-number: uint} {
    amount: uint,
    release-block: uint,
    released-to: principal
})

;; Read-only functions
(define-read-only (get-grant-info (grant-id uint))
    (map-get? grants grant-id)
)

(define-read-only (get-milestone-info (milestone-id uint))
    (map-get? milestones milestone-id)
)

(define-read-only (get-grant-milestone (grant-id uint) (milestone-number uint))
    (match (map-get? grant-milestones {grant-id: grant-id, milestone-number: milestone-number})
        milestone-id (map-get? milestones milestone-id)
        none
    )
)

(define-read-only (get-research-progress (grant-id uint))
    (map-get? research-progress grant-id)
)

(define-read-only (get-researcher-grants (researcher principal))
    (default-to (list) (map-get? researcher-grants researcher))
)

(define-read-only (get-total-grants)
    (var-get total-grants)
)

(define-read-only (get-total-funds-distributed)
    (var-get total-funds-distributed)
)

(define-read-only (get-next-grant-id)
    (var-get next-grant-id)
)

(define-read-only (get-grant-status (grant-id uint))
    (match (map-get? grants grant-id)
        grant (some {
            status: (get status grant),
            total-funding: (get total-funding grant),
            funds-released: (get funds-released grant),
            remaining-funds: (- (get total-funding grant) (get funds-released grant)),
            completion-rate: (if (> (get milestone-count grant) u0)
                                (/ (* (get completed-milestones grant) u100) 
                                   (get milestone-count grant))
                                u0)
        })
        none
    )
)

(define-read-only (calculate-milestone-funding (total-amount uint) (milestone-count uint))
    (if (> milestone-count u0)
        (/ total-amount milestone-count)
        u0
    )
)

(define-read-only (get-fund-release-info (grant-id uint) (milestone-number uint))
    (map-get? fund-releases {grant-id: grant-id, milestone-number: milestone-number})
)

;; Public functions
;; Create a research grant from an approved proposal
(define-public (create-grant 
    (proposal-id uint)
    (researcher principal)
    (title (string-ascii 100))
    (description (string-ascii 500))
    (total-funding uint)
    (research-category (string-ascii 50))
    (milestone-count uint)
)
    (let (
        (caller tx-sender)
        (grant-id (var-get next-grant-id))
    )
        (asserts! (> total-funding u0) ERR_INVALID_AMOUNT)
        (asserts! (and (> milestone-count u0) (<= milestone-count MAX_MILESTONES)) ERR_INVALID_MILESTONE_COUNT)
        (asserts! (is-none (map-get? grants grant-id)) ERR_GRANT_ALREADY_EXISTS)
        
        ;; Create the grant
        (map-set grants grant-id {
            proposal-id: proposal-id,
            researcher: researcher,
            title: title,
            description: description,
            total-funding: total-funding,
            funds-released: u0,
            research-category: research-category,
            creation-block: burn-block-height,
            status: "active",
            milestone-count: milestone-count,
            completed-milestones: u0
        })
        
        ;; Initialize research progress tracking
        (map-set research-progress grant-id {
            start-date: burn-block-height,
            expected-completion: (+ burn-block-height u52560), ;; Approximately 1 year
            actual-completion: none,
            progress-percentage: u0,
            last-update: burn-block-height,
            research-outputs: u0
        })
        
        ;; Add grant to researcher's list
        (let (
            (current-grants (get-researcher-grants researcher))
            (updated-grants (unwrap! (as-max-len? (append current-grants grant-id) u50) ERR_INVALID_AMOUNT))
        )
            (map-set researcher-grants researcher updated-grants)
        )
        
        ;; Update counters
        (var-set next-grant-id (+ grant-id u1))
        (var-set total-grants (+ (var-get total-grants) u1))
        
        (print {action: "grant-created", grant-id: grant-id, researcher: researcher, amount: total-funding})
        (ok grant-id)
    )
)

;; Create milestones for a grant
(define-public (create-milestone 
    (grant-id uint)
    (milestone-number uint)
    (title (string-ascii 100))
    (description (string-ascii 300))
    (funding-amount uint)
    (due-blocks uint)
)
    (let (
        (caller tx-sender)
        (milestone-id (var-get next-milestone-id))
        (grant (unwrap! (map-get? grants grant-id) ERR_GRANT_NOT_FOUND))
    )
        (asserts! (> funding-amount u0) ERR_INVALID_AMOUNT)
        (asserts! (<= milestone-number (get milestone-count grant)) ERR_INVALID_MILESTONE_COUNT)
        (asserts! (is-eq (get status grant) "active") ERR_GRANT_COMPLETED)
        
        ;; Create the milestone
        (map-set milestones milestone-id {
            grant-id: grant-id,
            milestone-number: milestone-number,
            title: title,
            description: description,
            funding-amount: funding-amount,
            due-block: (+ burn-block-height due-blocks),
            submitted: false,
            approved: false,
            submission-block: u0,
            approval-block: u0,
            evidence: ""
        })
        
        ;; Map grant milestone to milestone-id
        (map-set grant-milestones {grant-id: grant-id, milestone-number: milestone-number} milestone-id)
        
        ;; Update milestone ID counter
        (var-set next-milestone-id (+ milestone-id u1))
        
        (print {action: "milestone-created", grant-id: grant-id, milestone-id: milestone-id, number: milestone-number})
        (ok milestone-id)
    )
)

;; Submit milestone completion by researcher
(define-public (submit-milestone 
    (grant-id uint)
    (milestone-number uint)
    (evidence (string-ascii 200))
)
    (let (
        (caller tx-sender)
        (grant (unwrap! (map-get? grants grant-id) ERR_GRANT_NOT_FOUND))
        (milestone-id (unwrap! (map-get? grant-milestones {grant-id: grant-id, milestone-number: milestone-number}) ERR_MILESTONE_NOT_FOUND))
        (milestone (unwrap! (map-get? milestones milestone-id) ERR_MILESTONE_NOT_FOUND))
    )
        (asserts! (is-eq caller (get researcher grant)) ERR_NOT_RESEARCHER)
        (asserts! (not (get submitted milestone)) ERR_MILESTONE_ALREADY_SUBMITTED)
        (asserts! (is-eq (get status grant) "active") ERR_GRANT_COMPLETED)
        
        ;; Update milestone with submission info
        (map-set milestones milestone-id 
            (merge milestone {
                submitted: true,
                submission-block: burn-block-height,
                evidence: evidence
            })
        )
        
        ;; Update research progress
        (let (
            (progress (unwrap! (map-get? research-progress grant-id) ERR_GRANT_NOT_FOUND))
            (new-percentage (/ (* milestone-number u100) (get milestone-count grant)))
        )
            (map-set research-progress grant-id 
                (merge progress {
                    progress-percentage: new-percentage,
                    last-update: burn-block-height
                })
            )
        )
        
        (print {action: "milestone-submitted", grant-id: grant-id, milestone-number: milestone-number, researcher: caller})
        (ok true)
    )
)

;; Approve milestone completion (by DAO or authorized party)
(define-public (approve-milestone (grant-id uint) (milestone-number uint))
    (let (
        (caller tx-sender)
        (grant (unwrap! (map-get? grants grant-id) ERR_GRANT_NOT_FOUND))
        (milestone-id (unwrap! (map-get? grant-milestones {grant-id: grant-id, milestone-number: milestone-number}) ERR_MILESTONE_NOT_FOUND))
        (milestone (unwrap! (map-get? milestones milestone-id) ERR_MILESTONE_NOT_FOUND))
    )
        (asserts! (get submitted milestone) ERR_MILESTONE_NOT_APPROVED)
        (asserts! (not (get approved milestone)) ERR_MILESTONE_ALREADY_APPROVED)
        (asserts! (is-eq (get status grant) "active") ERR_GRANT_COMPLETED)
        
        ;; Approve the milestone
        (map-set milestones milestone-id 
            (merge milestone {
                approved: true,
                approval-block: burn-block-height
            })
        )
        
        ;; Update grant's completed milestone count
        (map-set grants grant-id 
            (merge grant {
                completed-milestones: (+ (get completed-milestones grant) u1)
            })
        )
        
        (print {action: "milestone-approved", grant-id: grant-id, milestone-number: milestone-number, approver: caller})
        (ok true)
    )
)

;; Release funds for approved milestone
(define-public (release-funds (grant-id uint) (milestone-number uint))
    (let (
        (caller tx-sender)
        (grant (unwrap! (map-get? grants grant-id) ERR_GRANT_NOT_FOUND))
        (milestone-id (unwrap! (map-get? grant-milestones {grant-id: grant-id, milestone-number: milestone-number}) ERR_MILESTONE_NOT_FOUND))
        (milestone (unwrap! (map-get? milestones milestone-id) ERR_MILESTONE_NOT_FOUND))
    )
        (asserts! (get approved milestone) ERR_MILESTONE_NOT_APPROVED)
        (asserts! (is-none (map-get? fund-releases {grant-id: grant-id, milestone-number: milestone-number})) ERR_FUNDS_ALREADY_RELEASED)
        (asserts! (is-eq (get status grant) "active") ERR_GRANT_COMPLETED)
        
        (let (
            (funding-amount (get funding-amount milestone))
            (new-funds-released (+ (get funds-released grant) funding-amount))
        )
            (asserts! (<= new-funds-released (get total-funding grant)) ERR_INSUFFICIENT_FUNDS)
            
            ;; Record fund release
            (map-set fund-releases {grant-id: grant-id, milestone-number: milestone-number} {
                amount: funding-amount,
                release-block: burn-block-height,
                released-to: (get researcher grant)
            })
            
            ;; Update grant funds released
            (map-set grants grant-id 
                (merge grant {
                    funds-released: new-funds-released
                })
            )
            
            ;; Update total funds distributed
            (var-set total-funds-distributed (+ (var-get total-funds-distributed) funding-amount))
            
            ;; Check if grant is completed
            (if (is-eq (get completed-milestones grant) (get milestone-count grant))
                (begin
                    (map-set grants grant-id 
                        (merge grant {status: "completed"})
                    )
                    (map-set research-progress grant-id 
                        (merge (unwrap! (map-get? research-progress grant-id) ERR_GRANT_NOT_FOUND) {
                            actual-completion: (some burn-block-height),
                            progress-percentage: u100
                        })
                    )
                )
                true
            )
            
            (print {action: "funds-released", grant-id: grant-id, milestone-number: milestone-number, amount: funding-amount})
            (ok funding-amount)
        )
    )
)

;; Update research progress
(define-public (update-research-progress (grant-id uint) (progress-percentage uint) (research-outputs uint))
    (let (
        (caller tx-sender)
        (grant (unwrap! (map-get? grants grant-id) ERR_GRANT_NOT_FOUND))
        (progress (unwrap! (map-get? research-progress grant-id) ERR_GRANT_NOT_FOUND))
    )
        (asserts! (is-eq caller (get researcher grant)) ERR_NOT_RESEARCHER)
        (asserts! (<= progress-percentage u100) ERR_INVALID_AMOUNT)
        (asserts! (is-eq (get status grant) "active") ERR_GRANT_COMPLETED)
        
        (map-set research-progress grant-id 
            (merge progress {
                progress-percentage: progress-percentage,
                last-update: burn-block-height,
                research-outputs: research-outputs
            })
        )
        
        (print {action: "progress-updated", grant-id: grant-id, progress: progress-percentage, outputs: research-outputs})
        (ok true)
    )
)

;; Get milestone summary for a grant
(define-read-only (get-milestone-summary (grant-id uint))
    (match (map-get? grants grant-id)
        grant (some {
            total-milestones: (get milestone-count grant),
            completed-milestones: (get completed-milestones grant),
            completion-rate: (if (> (get milestone-count grant) u0)
                               (/ (* (get completed-milestones grant) u100) 
                                  (get milestone-count grant))
                               u0),
            funds-released: (get funds-released grant),
            total-funding: (get total-funding grant)
        })
        none
    )
)

;; Get research statistics
(define-read-only (get-research-stats)
    {
        total-grants: (var-get total-grants),
        total-funds-distributed: (var-get total-funds-distributed),
        active-grants: u0 ;; Would need to iterate through grants to calculate
    }
)

;; Contract initialization
(begin
    (print "Climate Funding Contract deployed successfully")
)

;; title: climate-funding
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

