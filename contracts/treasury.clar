;; title: treasury
;; version: 1.0.0
;; summary: CityDAO Treasury Contract - Democratic fund management for smart cities
;; description: This contract manages city funds, budget allocations, project funding, and financial transparency for the CityDAO

;; traits
;;

;; token definitions
;;

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_INSUFFICIENT_FUNDS (err u201))
(define-constant ERR_INVALID_AMOUNT (err u202))
(define-constant ERR_BUDGET_NOT_FOUND (err u203))
(define-constant ERR_BUDGET_EXCEEDED (err u204))
(define-constant ERR_PROJECT_NOT_FOUND (err u205))
(define-constant ERR_PROJECT_ALREADY_FUNDED (err u206))
(define-constant ERR_INVALID_CATEGORY (err u207))
(define-constant ERR_PAYMENT_FAILED (err u208))
(define-constant ERR_BUDGET_ALREADY_EXISTS (err u209))

;; Budget categories
(define-constant CATEGORY_INFRASTRUCTURE u1)
(define-constant CATEGORY_SOCIAL u2)
(define-constant CATEGORY_ENVIRONMENT u3)
(define-constant CATEGORY_EMERGENCY u4)
(define-constant CATEGORY_ADMINISTRATION u5)

;; Spending limits (in microSTX)
(define-constant DAILY_SPENDING_LIMIT u10000000000) ;; 10,000 STX
(define-constant MONTHLY_SPENDING_LIMIT u100000000000) ;; 100,000 STX
(define-constant EMERGENCY_RESERVE_PERCENTAGE u20) ;; 20% of total funds

;; data vars
(define-data-var total-treasury-balance uint u0)
(define-data-var total-allocated uint u0)
(define-data-var total-spent uint u0)
(define-data-var budget-counter uint u0)
(define-data-var project-counter uint u0)
(define-data-var transaction-counter uint u0)

;; Daily and monthly spending tracking
(define-data-var current-day uint u0)
(define-data-var current-month uint u0)
(define-data-var daily-spent uint u0)
(define-data-var monthly-spent uint u0)

;; data maps

;; Budget allocations by category and year
(define-map budgets
    { category: uint, year: uint }
    {
        allocated-amount: uint,
        spent-amount: uint,
        remaining-amount: uint,
        created-height: uint,
        last-updated: uint
    }
)

;; Project funding requests
(define-map projects
    uint
    {
        title: (string-ascii 100),
        description: (string-ascii 500),
        category: uint,
        requested-amount: uint,
        approved-amount: uint,
        recipient: principal,
        requester: principal,
        status: uint, ;; 1=pending, 2=approved, 3=funded, 4=rejected
        created-height: uint,
        funded-height: (optional uint)
    }
)

;; Transaction history for transparency
(define-map transactions
    uint
    {
        transaction-type: uint, ;; 1=deposit, 2=budget_allocation, 3=project_funding, 4=withdrawal
        amount: uint,
        category: uint,
        project-id: (optional uint),
        recipient: (optional principal),
        description: (string-ascii 200),
        stacks-block-height: uint,
        executed-by: principal
    }
)

;; Revenue sources tracking
(define-map revenue-sources
    uint
    {
        source-name: (string-ascii 50),
        total-contributed: uint,
        last-contribution: uint,
        contribution-count: uint
    }
)

;; Multi-signature approvals for large transactions
(define-map transaction-approvals
    { transaction-id: uint, approver: principal }
    { approved: bool, approval-height: uint }
)

;; Emergency fund access control
(define-map emergency-access
    principal
    { authorized: bool, access-level: uint }
)

;; public functions

;; Deposit funds to treasury (anyone can contribute)
(define-public (deposit-funds (amount uint) (source-id uint))
    (let
        (
            (sender tx-sender)
        )
        (asserts! (> amount u0) ERR_INVALID_AMOUNT)
        
        ;; Transfer STX to contract
        (try! (stx-transfer? amount sender (as-contract tx-sender)))
        
        ;; Update treasury balance
        (var-set total-treasury-balance (+ (var-get total-treasury-balance) amount))
        
        ;; Update revenue source tracking
        (let
            ((source-data (default-to 
                { source-name: "Unknown", total-contributed: u0, last-contribution: u0, contribution-count: u0 }
                (map-get? revenue-sources source-id))))
            (map-set revenue-sources source-id {
                source-name: (get source-name source-data),
                total-contributed: (+ (get total-contributed source-data) amount),
                last-contribution: amount,
                contribution-count: (+ (get contribution-count source-data) u1)
            })
        )
        
        ;; Record transaction
        (let
            ((tx-id (+ (var-get transaction-counter) u1)))
            (map-set transactions tx-id {
                transaction-type: u1,
                amount: amount,
                category: u0,
                project-id: none,
                recipient: (some sender),
                description: "Treasury deposit",
                stacks-block-height: stacks-block-height,
                executed-by: sender
            })
            (var-set transaction-counter tx-id)
        )
        
        (ok amount)
    )
)

;; Create budget allocation for a category
(define-public (create-budget (category uint) (year uint) (amount uint))
    (let
        (
            (sender tx-sender)
            (budget-key { category: category, year: year })
        )
        (asserts! (is-eq sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (> amount u0) ERR_INVALID_AMOUNT)
        (asserts! (and (>= category CATEGORY_INFRASTRUCTURE) (<= category CATEGORY_ADMINISTRATION)) ERR_INVALID_CATEGORY)
        (asserts! (is-none (map-get? budgets budget-key)) ERR_BUDGET_ALREADY_EXISTS)
        (asserts! (>= (var-get total-treasury-balance) (+ (var-get total-allocated) amount)) ERR_INSUFFICIENT_FUNDS)
        
        ;; Create budget entry
        (map-set budgets budget-key {
            allocated-amount: amount,
            spent-amount: u0,
            remaining-amount: amount,
            created-height: stacks-block-height,
            last-updated: stacks-block-height
        })
        
        ;; Update totals
        (var-set total-allocated (+ (var-get total-allocated) amount))
        (var-set budget-counter (+ (var-get budget-counter) u1))
        
        ;; Record transaction
        (let
            ((tx-id (+ (var-get transaction-counter) u1)))
            (map-set transactions tx-id {
                transaction-type: u2,
                amount: amount,
                category: category,
                project-id: none,
                recipient: none,
                description: "Budget allocation",
                stacks-block-height: stacks-block-height,
                executed-by: sender
            })
            (var-set transaction-counter tx-id)
        )
        
        (ok budget-key)
    )
)

;; Submit project funding request
(define-public (submit-project-request 
    (title (string-ascii 100)) 
    (description (string-ascii 500))
    (category uint)
    (requested-amount uint)
    (recipient principal)
    )
    (let
        (
            (sender tx-sender)
            (new-project-id (+ (var-get project-counter) u1))
        )
        (asserts! (> requested-amount u0) ERR_INVALID_AMOUNT)
        (asserts! (and (>= category CATEGORY_INFRASTRUCTURE) (<= category CATEGORY_ADMINISTRATION)) ERR_INVALID_CATEGORY)
        
        (map-set projects new-project-id {
            title: title,
            description: description,
            category: category,
            requested-amount: requested-amount,
            approved-amount: u0,
            recipient: recipient,
            requester: sender,
            status: u1, ;; pending
            created-height: stacks-block-height,
            funded-height: none
        })
        
        (var-set project-counter new-project-id)
        
        (ok new-project-id)
    )
)

;; Approve project funding (admin only)
(define-public (approve-project (project-id uint) (approved-amount uint))
    (let
        (
            (sender tx-sender)
            (project-data (unwrap! (map-get? projects project-id) ERR_PROJECT_NOT_FOUND))
            (current-year (/ stacks-block-height u52560)) ;; Approximate blocks per year
            (budget-key { category: (get category project-data), year: current-year })
            (budget-data (unwrap! (map-get? budgets budget-key) ERR_BUDGET_NOT_FOUND))
        )
        (asserts! (is-eq sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (is-eq (get status project-data) u1) ERR_PROJECT_ALREADY_FUNDED) ;; must be pending
        (asserts! (<= approved-amount (get requested-amount project-data)) ERR_INVALID_AMOUNT)
        (asserts! (<= approved-amount (get remaining-amount budget-data)) ERR_BUDGET_EXCEEDED)
        
        ;; Update project status
        (map-set projects project-id
            (merge project-data {
                approved-amount: approved-amount,
                status: u2 ;; approved
            })
        )
        
        (ok true)
    )
)

;; Fund approved project
(define-public (fund-project (project-id uint))
    (let
        (
            (sender tx-sender)
            (project-data (unwrap! (map-get? projects project-id) ERR_PROJECT_NOT_FOUND))
            (current-year (/ stacks-block-height u52560))
            (budget-key { category: (get category project-data), year: current-year })
            (budget-data (unwrap! (map-get? budgets budget-key) ERR_BUDGET_NOT_FOUND))
            (amount (get approved-amount project-data))
            (recipient (get recipient project-data))
        )
        (asserts! (is-eq sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (is-eq (get status project-data) u2) ERR_PROJECT_ALREADY_FUNDED) ;; must be approved
        (asserts! (> amount u0) ERR_INVALID_AMOUNT)
        (asserts! (check-spending-limits amount) ERR_BUDGET_EXCEEDED) ;; Check daily/monthly limits
        
        ;; Transfer funds to recipient
        (try! (as-contract (stx-transfer? amount tx-sender recipient)))
        
        ;; Update project status
        (map-set projects project-id
            (merge project-data {
                status: u3, ;; funded
                funded-height: (some stacks-block-height)
            })
        )
        
        ;; Update budget
        (map-set budgets budget-key
            (merge budget-data {
                spent-amount: (+ (get spent-amount budget-data) amount),
                remaining-amount: (- (get remaining-amount budget-data) amount),
                last-updated: stacks-block-height
            })
        )
        
        ;; Update treasury totals
        (var-set total-treasury-balance (- (var-get total-treasury-balance) amount))
        (var-set total-spent (+ (var-get total-spent) amount))
        
        ;; Update spending tracking
        (update-spending-limits amount)
        
        ;; Record transaction
        (let
            ((tx-id (+ (var-get transaction-counter) u1)))
            (map-set transactions tx-id {
                transaction-type: u3,
                amount: amount,
                category: (get category project-data),
                project-id: (some project-id),
                recipient: (some recipient),
                description: "Project funding",
                stacks-block-height: stacks-block-height,
                executed-by: sender
            })
            (var-set transaction-counter tx-id)
        )
        
        (ok amount)
    )
)

;; Emergency fund access
(define-public (emergency-withdrawal (amount uint) (reason (string-ascii 200)))
    (let
        (
            (sender tx-sender)
            (emergency-reserve (/ (* (var-get total-treasury-balance) EMERGENCY_RESERVE_PERCENTAGE) u100))
        )
        (asserts! (default-to false (get authorized (map-get? emergency-access sender))) ERR_UNAUTHORIZED)
        (asserts! (<= amount emergency-reserve) ERR_INSUFFICIENT_FUNDS)
        (asserts! (> amount u0) ERR_INVALID_AMOUNT)
        
        ;; Transfer emergency funds
        (try! (as-contract (stx-transfer? amount tx-sender sender)))
        
        ;; Update treasury balance
        (var-set total-treasury-balance (- (var-get total-treasury-balance) amount))
        (var-set total-spent (+ (var-get total-spent) amount))
        
        ;; Record emergency transaction
        (let
            ((tx-id (+ (var-get transaction-counter) u1)))
            (map-set transactions tx-id {
                transaction-type: u4,
                amount: amount,
                category: CATEGORY_EMERGENCY,
                project-id: none,
                recipient: (some sender),
                description: reason,
                stacks-block-height: stacks-block-height,
                executed-by: sender
            })
            (var-set transaction-counter tx-id)
        )
        
        (ok amount)
    )
)

;; Authorize emergency access (admin only)
(define-public (authorize-emergency-access (user principal) (access-level uint))
    (let
        (
            (sender tx-sender)
        )
        (asserts! (is-eq sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        
        (map-set emergency-access user {
            authorized: true,
            access-level: access-level
        })
        
        (ok true)
    )
)

;; read only functions

;; Get treasury overview
(define-read-only (get-treasury-overview)
    {
        total-balance: (var-get total-treasury-balance),
        total-allocated: (var-get total-allocated),
        total-spent: (var-get total-spent),
        available-funds: (- (var-get total-treasury-balance) (var-get total-allocated)),
        emergency-reserve: (/ (* (var-get total-treasury-balance) EMERGENCY_RESERVE_PERCENTAGE) u100),
        total-budgets: (var-get budget-counter),
        total-projects: (var-get project-counter),
        total-transactions: (var-get transaction-counter)
    }
)

;; Get budget information
(define-read-only (get-budget-info (category uint) (year uint))
    (map-get? budgets { category: category, year: year })
)

;; Get project information
(define-read-only (get-project-info (project-id uint))
    (map-get? projects project-id)
)

;; Get transaction information
(define-read-only (get-transaction-info (transaction-id uint))
    (map-get? transactions transaction-id)
)

;; Get revenue source information
(define-read-only (get-revenue-source (source-id uint))
    (map-get? revenue-sources source-id)
)

;; Get spending limits status
(define-read-only (get-spending-limits-status)
    {
        daily-limit: DAILY_SPENDING_LIMIT,
        monthly-limit: MONTHLY_SPENDING_LIMIT,
        daily-spent: (var-get daily-spent),
        monthly-spent: (var-get monthly-spent),
        daily-remaining: (- DAILY_SPENDING_LIMIT (var-get daily-spent)),
        monthly-remaining: (- MONTHLY_SPENDING_LIMIT (var-get monthly-spent)),
        current-day: (var-get current-day),
        current-month: (var-get current-month)
    }
)

;; Check emergency access authorization
(define-read-only (get-emergency-access (user principal))
    (map-get? emergency-access user)
)

;; Calculate budget utilization for category
(define-read-only (get-budget-utilization (category uint) (year uint))
    (match (map-get? budgets { category: category, year: year })
        budget-data
        (let
            (
                (allocated (get allocated-amount budget-data))
                (spent (get spent-amount budget-data))
                (utilization-rate (if (> allocated u0) (/ (* spent u100) allocated) u0))
            )
            (some {
                allocated-amount: allocated,
                spent-amount: spent,
                remaining-amount: (get remaining-amount budget-data),
                utilization-rate: utilization-rate,
                is-over-budget: (> spent allocated)
            })
        )
        none
    )
)

;; Get financial summary by category
(define-read-only (get-category-summary (category uint) (year uint))
    (match (map-get? budgets { category: category, year: year })
        budget-data
        (some {
            category: category,
            year: year,
            allocated: (get allocated-amount budget-data),
            spent: (get spent-amount budget-data),
            remaining: (get remaining-amount budget-data),
            last-updated: (get last-updated budget-data)
        })
        none
    )
)

;; private functions

;; Check daily and monthly spending limits
(define-private (check-spending-limits (amount uint))
    (let
        (
            (current-day-calc (/ stacks-block-height u144)) ;; Approximate blocks per day
            (current-month-calc (/ stacks-block-height u4320)) ;; Approximate blocks per month
        )
        ;; Reset daily counter if new day
        (if (not (is-eq (var-get current-day) current-day-calc))
            (begin
                (var-set current-day current-day-calc)
                (var-set daily-spent u0)
            )
            true
        )
        
        ;; Reset monthly counter if new month
        (if (not (is-eq (var-get current-month) current-month-calc))
            (begin
                (var-set current-month current-month-calc)
                (var-set monthly-spent u0)
            )
            true
        )
        
        ;; Check if spending amount exceeds limits
        (and
            (<= (+ (var-get daily-spent) amount) DAILY_SPENDING_LIMIT)
            (<= (+ (var-get monthly-spent) amount) MONTHLY_SPENDING_LIMIT)
        )
    )
)

;; Update spending limits after successful transaction
(define-private (update-spending-limits (amount uint))
    (begin
        (var-set daily-spent (+ (var-get daily-spent) amount))
        (var-set monthly-spent (+ (var-get monthly-spent) amount))
        true
    )
)
