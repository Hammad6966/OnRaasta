# OnRaasta design diagrams

These Mermaid sources reconstruct the SDS diagram index from the current implementation. The SDS is preserved as the original specification. Path and provider differences are tracked in the [requirements audit](../SDS_REQUIREMENTS_AUDIT.md). The original milestone screenshots are still outstanding.

## D1 · Four-tier architecture

```mermaid
flowchart TD
  Mobile[Flutter Driver and Mechanic] -->|HTTPS| Node[Express and Socket.IO]
  Admin[Next.js Admin] -->|HTTPS| Node
  Node -->|Authenticated internal inference| AI[FastAPI]
  Node -->|Transactions and private files| Atlas[(MongoDB Atlas)]
  Node -->|Notification hints| FCM[Firebase Cloud Messaging]
```

## D2 · REST, sockets and AI proxy

```mermaid
flowchart LR
  Driver -->|Access token and text request| Node
  Mechanic -->|Access token and bid| Node
  Admin -->|Admin access token| Node
  Node -->|Shared service authentication| FastAPI
  Node -->|Authorized personal events and job hints| Driver
  Node -->|Authorized personal events and job hints| Mechanic
  Node -->|Admin namespace refresh hints| Admin
```

## D3 · Actors and use cases

```mermaid
flowchart LR
  Driver --> Breakdown[Report breakdown]
  Driver --> Review[Accept bid and review completed work]
  Driver --> Safety[SOS and temporary location sharing]
  Mechanic --> Repair[Offer price and repair assigned job]
  Admin --> Ops[Verify documents and review jobs, SOS and disputes]
  Device[ELM327 BLE adapter] --> Driver
  Breakdown --> Diagnose[AI fault suggestion]
```

## D4 · Domain classes

```mermaid
classDiagram
  User "1" --> "*" Job : owns
  User "1" --> "*" Vehicle : owns
  User "1" --> "0..1" Mechanic : role profile
  Mechanic "1" --> "*" Bid : submits
  Job "1" --> "*" Bid : receives
  Job "1" --> "0..1" Dispute : can have
  Job "1" *-- "0..1" Review : embeds
  Job "1" --> "0..3" JobPhoto : attaches
```

## D5 · Breakdown and diagnosis

```mermaid
flowchart TD
  Draft[Enter description or transcribe speech] --> Confirm[Confirm fault or select manually]
  Confirm --> Pin[Adjust and confirm breakdown coordinates]
  Pin --> Create[Save the request]
  Create --> Photos[Attempt optional authorized photo uploads]
  Create --> Dispatch[Notify eligible online mechanics]
  Photos --> Offers[Open persisted bid list]
```

## D6 · Bid submission and acceptance

```mermaid
flowchart LR
  Request[Authorized open request] --> Offer[Submit labour, parts, ETA and optional ETB]
  Offer --> Validate[Validate eligibility, deadlines and one offer per mechanic]
  Validate --> Compare[Driver compares persisted offers]
  Compare --> Assign[Atomic accepted bid and agreed price]
  Assign --> Travel[Mechanic starts travel explicitly]
```

## D7 · Document verification

```mermaid
flowchart LR
  Upload[Mechanic uploads evidence privately] --> Submit[Submit evidence revision]
  Submit --> Review[Admin reviews private files]
  Review -->|Verify or reject with reason| Record[Record decision and notify mechanic]
  Record --> Eligibility[Account approval and document eligibility evaluated separately]
```

## D8 · Job lifecycle sequence

```mermaid
sequenceDiagram
  participant D as Driver
  participant N as Node API
  participant M as Mechanic
  D->>N: Confirm point and create request
  N-->>M: Authorized nearby job hint
  M->>N: Submit bid
  N-->>D: Persisted offer hint
  D->>N: Accept pending offer
  N-->>M: Assignment hint
  M->>N: Travel and authorized location observations
  M->>N: Arrive, start and complete
  D->>N: Confirm review for completed job
```

## D9 · Registration and OTP

```mermaid
sequenceDiagram
  participant A as Flutter
  participant N as Node API
  participant V as Configured verifier
  A->>N: Validated signup
  N->>V: Start OTP challenge
  N-->>A: Opaque registration proof
  A->>N: Proof and six-digit code
  N->>V: Verify the current challenge
  N-->>A: Session tokens after atomic success
```

## D10 · SOS sequence

```mermaid
sequenceDiagram
  participant D as Driver
  participant N as Node API
  participant A as Admin
  D->>N: Confirm SOS with genuine location or unavailable state
  N-->>D: Recorded alert
  N-->>A: Authorized SOS refresh hint
  A->>N: Resolve with an audit reason
  Note over D: Native calling and sharing are separate actions
```

## D11 · Job state machine

```mermaid
stateDiagram-v2
  [*] --> pending
  pending --> bidding
  pending --> cancelled
  bidding --> cancelled
  bidding --> accepted
  accepted --> en_route
  en_route --> arrived
  arrived --> in_progress
  in_progress --> completed
  in_progress --> disputed
  disputed --> completed: Admin favours Mechanic
  disputed --> cancelled: Admin favours Driver
  completed --> [*]
  cancelled --> [*]
```

The state diagram highlights primary transitions. The [lifecycle policy](../registration-and-job-lifecycle.md) specifies the retained pre-arrival cancellation window and separate Admin authority.

## D12 · Persistence relationships

```mermaid
erDiagram
  USER ||--o{ JOB : creates
  USER ||--o{ VEHICLE : owns
  USER ||--o{ REFRESH_SESSION : authorizes
  USER ||--o{ NOTIFICATION : receives
  MECHANIC ||--o{ BID : submits
  JOB ||--o{ BID : receives
  JOB ||--o| DISPUTE : may_open
  JOB ||--o{ JOB_PHOTO : retains_temporarily
  USER ||--o{ SOS_ALERT : reports
```

Review and agreed/completed accounting are embedded in Job. Document evidence uses private GridFS. No OBD reading or DTC is written to this data model.
