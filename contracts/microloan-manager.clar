;; Microloan Manager Smart Contract
;; Manages loan applications, creditworthiness assessment, repayment tracking, and default handling

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-insufficient-funds (err u103))
(define-constant err-loan-not-active (err u104))
(define-constant err-already-disbursed (err u105))
(define-constant err-payment-overdue (err u106))
(define-constant err-invalid-amount (err u107))
(define-constant err-loan-exists (err u108))

;; Loan Status Constants
(define-constant status-pending u1)
(define-constant status-approved u2)
(define-constant status-disbursed u3)
(define-constant status-active u4)
(define-constant status-completed u5)
(define-constant status-defaulted u6)

;; Credit Score Constants
(define-constant min-credit-score u300)
(define-constant max-credit-score u850)
(define-constant default-credit-score u600)

;; Data Variables
(define-data-var loan-nonce uint u0)
(define-data-var total-loans-issued uint u0)
(define-data-var total-defaults uint u0)

;; Data Maps

;; Loan Records
(define-map loans
    { loan-id: uint }
    {
        borrower: principal,
        lender: principal,
        amount: uint,
        interest-rate: uint,
        term-months: uint,
        monthly-payment: uint,
        total-repayable: uint,
        amount-paid: uint,
        status: uint,
        purpose: (string-ascii 200),
        created-at: uint,
        disbursed-at: uint,
        due-date: uint
    }
)

;; Borrower Credit Profiles
(define-map credit-profiles
    { borrower: principal }
    {
        credit-score: uint,
        total-borrowed: uint,
        total-repaid: uint,
        active-loans: uint,
        completed-loans: uint,
        defaulted-loans: uint,
        last-updated: uint
    }
)

;; Repayment History
(define-map repayment-records
    { loan-id: uint, payment-number: uint }
    {
        amount: uint,
        paid-at: uint,
        paid-by: principal
    }
)

;; Payment Counts
(define-map payment-count
    { loan-id: uint }
    { count: uint }
)

;; Lender Funds
(define-map lender-balances
    { lender: principal }
    { available: uint, locked: uint }
)

;; Read-only functions

(define-read-only (get-loan (loan-id uint))
    (map-get? loans { loan-id: loan-id })
)

(define-read-only (get-credit-profile (borrower principal))
    (default-to
        {
            credit-score: default-credit-score,
            total-borrowed: u0,
            total-repaid: u0,
            active-loans: u0,
            completed-loans: u0,
            defaulted-loans: u0,
            last-updated: u0
        }
        (map-get? credit-profiles { borrower: borrower })
    )
)

(define-read-only (get-credit-score (borrower principal))
    (get credit-score (get-credit-profile borrower))
)

(define-read-only (get-repayment-record (loan-id uint) (payment-number uint))
    (map-get? repayment-records { loan-id: loan-id, payment-number: payment-number })
)

(define-read-only (get-payment-count (loan-id uint))
    (default-to u0
        (get count (map-get? payment-count { loan-id: loan-id }))
    )
)

(define-read-only (get-lender-balance (lender principal))
    (default-to { available: u0, locked: u0 }
        (map-get? lender-balances { lender: lender })
    )
)

(define-read-only (calculate-interest-rate (credit-score uint))
    (if (>= credit-score u750)
        u5  ;; 5% for excellent credit
        (if (>= credit-score u650)
            u8  ;; 8% for good credit
            (if (>= credit-score u550)
                u12  ;; 12% for fair credit
                u18  ;; 18% for poor credit
            )
        )
    )
)

(define-read-only (calculate-monthly-payment (amount uint) (interest-rate uint) (term-months uint))
    (let
        (
            (total-interest (/ (* amount interest-rate) u100))
            (total-repayable (+ amount total-interest))
        )
        (/ total-repayable term-months)
    )
)

;; Public functions

;; Apply for loan
(define-public (apply-for-loan 
    (amount uint)
    (term-months uint)
    (purpose (string-ascii 200))
)
    (let
        (
            (loan-id (+ (var-get loan-nonce) u1))
            (borrower tx-sender)
            (credit-score (get-credit-score borrower))
            (interest-rate (calculate-interest-rate credit-score))
            (monthly-payment (calculate-monthly-payment amount interest-rate term-months))
            (total-repayable (+ amount (/ (* amount interest-rate) u100)))
            (current-height stacks-block-height)
        )
        (asserts! (> amount u0) err-invalid-amount)
        (asserts! (> term-months u0) err-invalid-amount)
        (map-set loans
            { loan-id: loan-id }
            {
                borrower: borrower,
                lender: contract-owner,
                amount: amount,
                interest-rate: interest-rate,
                term-months: term-months,
                monthly-payment: monthly-payment,
                total-repayable: total-repayable,
                amount-paid: u0,
                status: status-pending,
                purpose: purpose,
                created-at: current-height,
                disbursed-at: u0,
                due-date: u0
            }
        )
        (var-set loan-nonce loan-id)
        (ok loan-id)
    )
)

;; Approve and fund loan
(define-public (approve-loan (loan-id uint))
    (let
        (
            (loan (unwrap! (map-get? loans { loan-id: loan-id }) err-not-found))
            (lender tx-sender)
            (current-height stacks-block-height)
        )
        (asserts! (is-eq (get status loan) status-pending) err-loan-not-active)
        (map-set loans
            { loan-id: loan-id }
            (merge loan {
                lender: lender,
                status: status-approved
            })
        )
        (ok true)
    )
)

;; Disburse funds to borrower
(define-public (disburse-loan (loan-id uint))
    (let
        (
            (loan (unwrap! (map-get? loans { loan-id: loan-id }) err-not-found))
            (current-height stacks-block-height)
            (due-date (+ current-height (* (get term-months loan) u720)))
        )
        (asserts! (is-eq tx-sender (get lender loan)) err-unauthorized)
        (asserts! (is-eq (get status loan) status-approved) err-loan-not-active)
        (map-set loans
            { loan-id: loan-id }
            (merge loan {
                status: status-active,
                disbursed-at: current-height,
                due-date: due-date
            })
        )
        (unwrap! (update-borrower-profile (get borrower loan) (get amount loan) true) (err u109))
        (var-set total-loans-issued (+ (var-get total-loans-issued) u1))
        (ok true)
    )
)

;; Make repayment
(define-public (make-repayment (loan-id uint) (amount uint))
    (let
        (
            (loan (unwrap! (map-get? loans { loan-id: loan-id }) err-not-found))
            (current-count (get-payment-count loan-id))
            (new-count (+ current-count u1))
            (new-amount-paid (+ (get amount-paid loan) amount))
            (current-height stacks-block-height)
        )
        (asserts! (is-eq tx-sender (get borrower loan)) err-unauthorized)
        (asserts! (is-eq (get status loan) status-active) err-loan-not-active)
        (asserts! (> amount u0) err-invalid-amount)
        (map-set repayment-records
            { loan-id: loan-id, payment-number: new-count }
            {
                amount: amount,
                paid-at: current-height,
                paid-by: tx-sender
            }
        )
        (map-set payment-count
            { loan-id: loan-id }
            { count: new-count }
        )
        (map-set loans
            { loan-id: loan-id }
            (merge loan {
                amount-paid: new-amount-paid,
                status: (if (>= new-amount-paid (get total-repayable loan))
                    status-completed
                    status-active
                )
            })
        )
        (if (>= new-amount-paid (get total-repayable loan))
            (complete-loan loan-id)
            (ok true)
        )
    )
)

;; Handle loan default
(define-public (declare-default (loan-id uint))
    (let
        (
            (loan (unwrap! (map-get? loans { loan-id: loan-id }) err-not-found))
            (current-height stacks-block-height)
        )
        (asserts! (or (is-eq tx-sender (get lender loan)) (is-eq tx-sender contract-owner)) err-unauthorized)
        (asserts! (is-eq (get status loan) status-active) err-loan-not-active)
        (asserts! (> current-height (get due-date loan)) err-payment-overdue)
        (map-set loans
            { loan-id: loan-id }
            (merge loan { status: status-defaulted })
        )
        (unwrap! (update-credit-on-default (get borrower loan)) (err u109))
        (var-set total-defaults (+ (var-get total-defaults) u1))
        (ok true)
    )
)

;; Private functions

(define-private (update-borrower-profile (borrower principal) (amount uint) (is-new-loan bool))
    (let
        (
            (profile (get-credit-profile borrower))
            (current-height stacks-block-height)
        )
        (map-set credit-profiles
            { borrower: borrower }
            {
                credit-score: (get credit-score profile),
                total-borrowed: (+ (get total-borrowed profile) amount),
                total-repaid: (get total-repaid profile),
                active-loans: (if is-new-loan (+ (get active-loans profile) u1) (get active-loans profile)),
                completed-loans: (get completed-loans profile),
                defaulted-loans: (get defaulted-loans profile),
                last-updated: current-height
            }
        )
        (ok true)
    )
)

(define-private (complete-loan (loan-id uint))
    (let
        (
            (loan (unwrap! (map-get? loans { loan-id: loan-id }) err-not-found))
            (profile (get-credit-profile (get borrower loan)))
            (current-height stacks-block-height)
            (new-score (if (< (get credit-score profile) max-credit-score)
                (+ (get credit-score profile) u10)
                max-credit-score
            ))
        )
        (map-set credit-profiles
            { borrower: (get borrower loan) }
            {
                credit-score: new-score,
                total-borrowed: (get total-borrowed profile),
                total-repaid: (+ (get total-repaid profile) (get amount-paid loan)),
                active-loans: (if (> (get active-loans profile) u0) (- (get active-loans profile) u1) u0),
                completed-loans: (+ (get completed-loans profile) u1),
                defaulted-loans: (get defaulted-loans profile),
                last-updated: current-height
            }
        )
        (ok true)
    )
)

(define-private (update-credit-on-default (borrower principal))
    (let
        (
            (profile (get-credit-profile borrower))
            (current-height stacks-block-height)
            (new-score (if (> (get credit-score profile) (+ min-credit-score u50))
                (- (get credit-score profile) u50)
                min-credit-score
            ))
        )
        (map-set credit-profiles
            { borrower: borrower }
            {
                credit-score: new-score,
                total-borrowed: (get total-borrowed profile),
                total-repaid: (get total-repaid profile),
                active-loans: (if (> (get active-loans profile) u0) (- (get active-loans profile) u1) u0),
                completed-loans: (get completed-loans profile),
                defaulted-loans: (+ (get defaulted-loans profile) u1),
                last-updated: current-height
            }
        )
        (ok true)
    )
)

