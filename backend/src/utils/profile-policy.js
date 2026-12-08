exports.skills = ['Engine Repair', 'Tyre Change', 'Battery', 'Brakes', 'AC Repair', 'Electrical', 'Body Work', 'Towing', 'Tyre Specialist', 'Auto Electrician', 'Engine Specialist', 'General Mechanic', 'Brake Specialist', 'Transmission Specialist', 'AC Specialist', 'Suspension Specialist'];

// Account eligibility and document evidence are deliberately independent.
exports.approvalStatus = m => m.isApproved ? 'approved' : ['rejected', 'revoked'].includes(m.approval?.status) ? m.approval.status : 'pending';
exports.cnicStatus = mechanic => {
  const evidence = mechanic.verification;
  if (!['cnic_front', 'cnic_back'].every(kind => evidence?.files?.some(file => file.kind === kind && file.fileId))) return 'not_verified';
  if (evidence.status === 'submitted') return 'pending';
  if (evidence.status === 'verified' && evidence.reviewedAt) return 'verified';
  return evidence.status === 'rejected' ? 'rejected' : 'not_verified';
};
