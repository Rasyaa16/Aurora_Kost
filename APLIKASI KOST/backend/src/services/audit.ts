import { PoolClientLike, getPool } from '../db/pool.js';

export interface AuditInput {
  actorUserId: number;
  action: string;
  resourceType: string;
  resourceId?: number | null;
  oldValue?: unknown;
  newValue?: unknown;
  reason?: string | null;
  requestId?: string | null;
  ipAddress?: string | null;
  userAgent?: string | null;
}

export async function recordAdminAudit(
  input: AuditInput,
  client?: PoolClientLike
): Promise<void> {
  const db = client ?? getPool();
  await db.query(
    `INSERT INTO admin_audit_logs
      (actor_user_id, action, resource_type, resource_id, old_value, new_value, reason, request_id, ip_address, user_agent)
     VALUES ($1, $2, $3, $4, $5::jsonb, $6::jsonb, $7, $8, $9, $10)`,
    [
      input.actorUserId,
      input.action,
      input.resourceType,
      input.resourceId ?? null,
      input.oldValue !== undefined ? JSON.stringify(input.oldValue) : null,
      input.newValue !== undefined ? JSON.stringify(input.newValue) : null,
      input.reason ?? null,
      input.requestId ?? null,
      input.ipAddress ?? null,
      input.userAgent ?? null,
    ]
  );
}
