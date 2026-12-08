export interface Account {
  _id: string; name: string; email?: string; phone: string; role: string;
  isActive: boolean; isVerified: boolean; revision: number; createdAt?: string; updatedAt?: string;
  mechanic?: Mechanic | null;
}
export interface Mechanic {
  _id: string; userId: string; user?: Account; skills: string[]; serviceRadius: number;
  shopAddress?: string; isApproved: boolean; accountApprovalStatus: string; revision: number;
  rating?: number; reviewCount?: number;
  createdAt?: string; updatedAt?: string;
  approval?: { method?: string; reason?: string; decidedAt?: string; decidedBy?: string };
  documents: { status: string; evidenceAvailable: boolean; verificationAvailable: boolean; submittedKinds?: string[]; submittedAt?: string; revision?: number };
}
export interface AuditLog {
  _id: string; adminId: string; targetId: string; targetType: string; action: string;
  reason: string; createdAt: string; previous: object; next: object;
}
export interface Listing<T> { success: boolean; data: T[]; pagination: { page: number; limit: number; total: number; hasMore: boolean }; counts?: Record<string, number> }

export interface BookedAmounts {
  grossMinor: string; commissionMinor: string; netMinor: string;
  completedJobs: number; pricedJobs: number; unpricedJobs: number;
}

interface JobPerson { id: string; name: string | null }
export interface JobRow {
  _id: string; status: string; createdAt: string | null; fault: string | null;
  driver: JobPerson | null; mechanic: JobPerson | null;
}
export interface JobPrice { labourMinor: number; partsMinor: number; totalMinor: number }
export interface JobDetail extends JobRow {
  disputeId?: string | null;
  description?: string; address: string | null; milestones: Record<string, string>;
  cancellation: { adminId: string; reason: string; recordedAt: string } | null;
  acceptedBidId: string | null; currency: 'PKR'; paymentBasis: 'not_recorded';
  estimate: { minPkr: number; maxPkr: number } | null; agreed: JobPrice | null;
  booked: (JobPrice & { commissionMinor: number; netMinor: number; recordedAt: string }) | null;
  review: { stars: number; comment?: string; tags?: string[]; createdAt?: string; isFlagged?: boolean } | null;
  bids: { _id: string; mechanic: JobPerson | null; status: string; price: JobPrice | null; etaMinutes: number | null; estimatedBookingAt?: string | null; createdAt: string | null }[];
  bidPagination: Listing<never>['pagination'];
}
