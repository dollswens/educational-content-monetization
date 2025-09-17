;; Student Achievement Tracker
;; Tracks student learning progress and issues blockchain-verified certificates

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-not-authorized (err u200))
(define-constant err-student-not-found (err u201))
(define-constant err-course-not-found (err u202))
(define-constant err-achievement-not-found (err u203))
(define-constant err-invalid-score (err u204))
(define-constant err-certificate-exists (err u205))
(define-constant err-insufficient-progress (err u206))
(define-constant err-group-not-found (err u207))
(define-constant err-already-enrolled (err u208))
(define-constant err-invalid-skill-level (err u209))

;; Data Variables
(define-data-var next-student-id uint u1)
(define-data-var next-course-id uint u1)
(define-data-var next-achievement-id uint u1)
(define-data-var next-certificate-id uint u1)
(define-data-var next-group-id uint u1)
(define-data-var minimum-pass-score uint u70) ;; 70% minimum to pass

;; Data Maps

;; Student profiles and progress tracking
(define-map student-profiles
  { student: principal }
  {
    student-id: uint,
    name: (string-ascii 100),
    email: (string-ascii 100),
    enrollment-date: uint,
    total-courses: uint,
    completed-courses: uint,
    total-achievements: uint,
    skill-points: uint,
    learning-streak: uint,
    last-activity: uint
  }
)

;; Course information and structure
(define-map learning-courses
  { course-id: uint }
  {
    creator: principal,
    title: (string-ascii 200),
    description: (string-ascii 500),
    category: (string-ascii 50),
    difficulty-level: uint, ;; 1-5 scale
    duration-weeks: uint,
    skill-points-reward: uint,
    prerequisites: (list 10 uint), ;; List of required course IDs
    is-active: bool,
    created-at: uint
  }
)

;; Student enrollments and progress
(define-map course-enrollments
  { student: principal, course-id: uint }
  {
    enrolled-at: uint,
    progress-percentage: uint,
    current-module: uint,
    completion-date: (optional uint),
    final-score: (optional uint),
    is-completed: bool,
    time-spent: uint ;; in minutes
  }
)

;; Individual achievements and milestones
(define-map student-achievements
  { achievement-id: uint }
  {
    student: principal,
    course-id: uint,
    achievement-type: (string-ascii 50), ;; "module", "quiz", "project", "certification"
    title: (string-ascii 200),
    description: (string-ascii 300),
    points-earned: uint,
    evidence-hash: (buff 32),
    earned-at: uint,
    verified-by: (optional principal)
  }
)

;; Blockchain certificates
(define-map issued-certificates
  { certificate-id: uint }
  {
    student: principal,
    course-id: uint,
    certificate-type: (string-ascii 50), ;; "completion", "excellence", "mastery"
    grade: (string-ascii 10), ;; "A+", "A", "B+", etc.
    final-score: uint,
    skill-areas: (list 20 (string-ascii 30)),
    issued-at: uint,
    issued-by: principal,
    certificate-hash: (buff 32),
    is-verified: bool
  }
)

;; Learning groups and collaboration
(define-map learning-groups
  { group-id: uint }
  {
    group-name: (string-ascii 100),
    course-id: uint,
    facilitator: principal,
    max-members: uint,
    current-members: uint,
    created-at: uint,
    is-active: bool
  }
)

;; Public Functions

;; Register student profile
(define-public (register-student (name (string-ascii 100)) (email (string-ascii 100)))
  (let (
    (student tx-sender)
    (student-id (var-get next-student-id))
  )
    (asserts! (is-none (map-get? student-profiles { student: student })) err-already-enrolled)
    
    (map-set student-profiles
      { student: student }
      {
        student-id: student-id,
        name: name,
        email: email,
        enrollment-date: block-height,
        total-courses: u0,
        completed-courses: u0,
        total-achievements: u0,
        skill-points: u0,
        learning-streak: u0,
        last-activity: block-height
      }
    )
    
    (var-set next-student-id (+ student-id u1))
    (ok student-id)
  )
)

;; Create learning course (educators only)
(define-public (create-course 
  (title (string-ascii 200))
  (description (string-ascii 500))
  (category (string-ascii 50))
  (difficulty-level uint)
  (duration-weeks uint)
  (skill-points-reward uint)
)
  (let (
    (course-id (var-get next-course-id))
    (creator tx-sender)
  )
    (asserts! (<= difficulty-level u5) err-invalid-skill-level)
    
    (map-set learning-courses
      { course-id: course-id }
      {
        creator: creator,
        title: title,
        description: description,
        category: category,
        difficulty-level: difficulty-level,
        duration-weeks: duration-weeks,
        skill-points-reward: skill-points-reward,
        prerequisites: (list),
        is-active: true,
        created-at: block-height
      }
    )
    
    (var-set next-course-id (+ course-id u1))
    (ok course-id)
  )
)

;; Enroll in course
(define-public (enroll-in-course (course-id uint))
  (let ((student tx-sender))
    (asserts! (is-some (map-get? student-profiles { student: student })) err-student-not-found)
    (asserts! (is-some (map-get? learning-courses { course-id: course-id })) err-course-not-found)
    (asserts! (is-none (map-get? course-enrollments { student: student, course-id: course-id })) err-already-enrolled)
    
    (map-set course-enrollments
      { student: student, course-id: course-id }
      {
        enrolled-at: block-height,
        progress-percentage: u0,
        current-module: u1,
        completion-date: none,
        final-score: none,
        is-completed: false,
        time-spent: u0
      }
    )
    
    ;; Update student stats
    (match (map-get? student-profiles { student: student })
      profile-data
      (map-set student-profiles
        { student: student }
        (merge profile-data {
          total-courses: (+ (get total-courses profile-data) u1),
          last-activity: block-height
        })
      )
      false
    )
    
    (ok true)
  )
)

;; Update learning progress
(define-public (update-progress 
  (student principal)
  (course-id uint)
  (progress-percentage uint)
  (current-module uint)
  (time-spent uint)
)
  (begin
    (asserts! (is-some (map-get? learning-courses { course-id: course-id })) err-course-not-found)
    (asserts! (<= progress-percentage u100) err-invalid-score)
    
    ;; Verify authorization
    (asserts! (match (map-get? learning-courses { course-id: course-id })
      course-data
      (or (is-eq tx-sender (get creator course-data)) (is-eq tx-sender contract-owner))
      false
    ) err-not-authorized)
    
    (match (map-get? course-enrollments { student: student, course-id: course-id })
      enrollment-data
      (begin
        (map-set course-enrollments
          { student: student, course-id: course-id }
          (merge enrollment-data {
            progress-percentage: progress-percentage,
            current-module: current-module,
            time-spent: (+ (get time-spent enrollment-data) time-spent)
          })
        )
        
        ;; Update student activity
        (match (map-get? student-profiles { student: student })
          profile-data
          (map-set student-profiles
            { student: student }
            (merge profile-data { last-activity: block-height })
          )
          false
        )
        
        (ok true)
      )
      err-student-not-found
    )
  )
)

;; Record achievement
(define-public (record-achievement
  (student principal)
  (course-id uint)
  (achievement-type (string-ascii 50))
  (title (string-ascii 200))
  (description (string-ascii 300))
  (points-earned uint)
  (evidence-hash (buff 32))
)
  (let ((achievement-id (var-get next-achievement-id)))
    ;; Verify authorization (course creator or contract owner)
    (asserts! (match (map-get? learning-courses { course-id: course-id })
      course-data
      (or (is-eq tx-sender (get creator course-data)) (is-eq tx-sender contract-owner))
      false
    ) err-not-authorized)
    
    (map-set student-achievements
      { achievement-id: achievement-id }
      {
        student: student,
        course-id: course-id,
        achievement-type: achievement-type,
        title: title,
        description: description,
        points-earned: points-earned,
        evidence-hash: evidence-hash,
        earned-at: block-height,
        verified-by: (some tx-sender)
      }
    )
    
    ;; Update student profile
    (match (map-get? student-profiles { student: student })
      profile-data
      (map-set student-profiles
        { student: student }
        (merge profile-data {
          total-achievements: (+ (get total-achievements profile-data) u1),
          skill-points: (+ (get skill-points profile-data) points-earned)
        })
      )
      false
    )
    
    (var-set next-achievement-id (+ achievement-id u1))
    (ok achievement-id)
  )
)

;; Complete course and issue certificate
(define-public (complete-course (student principal) (course-id uint) (final-score uint))
  (let (
    (certificate-id (var-get next-certificate-id))
    (evidence-hash 0x0000000000000000000000000000000000000000000000000000000000000000)
  )
    (asserts! (<= final-score u100) err-invalid-score)
    (asserts! (>= final-score (var-get minimum-pass-score)) err-insufficient-progress)
    
    ;; Verify authorization
    (asserts! (match (map-get? learning-courses { course-id: course-id })
      course-data
      (or (is-eq tx-sender (get creator course-data)) (is-eq tx-sender contract-owner))
      false
    ) err-not-authorized)
    
    ;; Verify enrollment exists
    (asserts! (is-some (map-get? course-enrollments { student: student, course-id: course-id })) err-student-not-found)
    
    ;; Update enrollment status
    (unwrap! (match (map-get? course-enrollments { student: student, course-id: course-id })
      enrollment-data
      (ok (map-set course-enrollments
        { student: student, course-id: course-id }
        (merge enrollment-data {
          completion-date: (some block-height),
          final-score: (some final-score),
          is-completed: true,
          progress-percentage: u100
        })
      ))
      err-student-not-found
    ) err-student-not-found)
    
    ;; Determine certificate type and grade
    (let (
      (cert-type (if (>= final-score u90) "excellence" (if (>= final-score u80) "completion" "basic")))
      (grade (if (>= final-score u97) "A+" (if (>= final-score u93) "A" (if (>= final-score u90) "A-" (if (>= final-score u87) "B+" (if (>= final-score u83) "B" "B-"))))))
      (cert-hash (sha256 (concat evidence-hash (unwrap-panic (to-consensus-buff? block-height)))))
    )
      ;; Issue certificate
      (map-set issued-certificates
        { certificate-id: certificate-id }
        {
          student: student,
          course-id: course-id,
          certificate-type: cert-type,
          grade: grade,
          final-score: final-score,
          skill-areas: (list "general-education"),
          issued-at: block-height,
          issued-by: tx-sender,
          certificate-hash: cert-hash,
          is-verified: true
        }
      )
      
      ;; Update student completion stats
      (match (map-get? student-profiles { student: student })
        profile-data
        (begin
          (map-set student-profiles
            { student: student }
            (merge profile-data {
              completed-courses: (+ (get completed-courses profile-data) u1)
            })
          )
          
          ;; Award course completion skill points
          (match (map-get? learning-courses { course-id: course-id })
            course-info
            (map-set student-profiles
              { student: student }
              (merge (unwrap-panic (map-get? student-profiles { student: student })) {
                skill-points: (+ (get skill-points profile-data) (get skill-points-reward course-info))
              })
            )
            false
          )
        )
        false
      )
      
      (var-set next-certificate-id (+ certificate-id u1))
      (ok certificate-id)
    )
  )
)

;; Create learning group
(define-public (create-learning-group 
  (group-name (string-ascii 100))
  (course-id uint)
  (max-members uint)
)
  (let (
    (group-id (var-get next-group-id))
    (facilitator tx-sender)
  )
    (asserts! (is-some (map-get? learning-courses { course-id: course-id })) err-course-not-found)
    
    (map-set learning-groups
      { group-id: group-id }
      {
        group-name: group-name,
        course-id: course-id,
        facilitator: facilitator,
        max-members: max-members,
        current-members: u0,
        created-at: block-height,
        is-active: true
      }
    )
    
    (var-set next-group-id (+ group-id u1))
    (ok group-id)
  )
)

;; Submit peer assessment
(define-public (submit-peer-assessment
  (assessed-student principal)
  (course-id uint)
  (collaboration-score uint)
  (communication-score uint)
  (contribution-score uint)
  (feedback (string-ascii 300))
)
  (let ((assessor tx-sender))
    (asserts! (<= collaboration-score u10) err-invalid-score)
    (asserts! (<= communication-score u10) err-invalid-score)
    (asserts! (<= contribution-score u10) err-invalid-score)
    
    (ok (/ (+ collaboration-score communication-score contribution-score) u3))
  )
)

;; Read-only Functions

;; Get student profile
(define-read-only (get-student-profile (student principal))
  (map-get? student-profiles { student: student })
)

;; Get course details
(define-read-only (get-course-details (course-id uint))
  (map-get? learning-courses { course-id: course-id })
)

;; Get enrollment status
(define-read-only (get-enrollment-status (student principal) (course-id uint))
  (map-get? course-enrollments { student: student, course-id: course-id })
)

;; Get achievement details
(define-read-only (get-achievement-details (achievement-id uint))
  (map-get? student-achievements { achievement-id: achievement-id })
)

;; Get certificate details
(define-read-only (get-certificate-details (certificate-id uint))
  (map-get? issued-certificates { certificate-id: certificate-id })
)

;; Get learning group info
(define-read-only (get-learning-group-info (group-id uint))
  (map-get? learning-groups { group-id: group-id })
)

;; Get platform statistics
(define-read-only (get-platform-stats)
  {
    total-students: (var-get next-student-id),
    total-courses: (var-get next-course-id),
    total-achievements: (var-get next-achievement-id),
    total-certificates: (var-get next-certificate-id),
    total-groups: (var-get next-group-id),
    minimum-pass-score: (var-get minimum-pass-score)
  }
)
