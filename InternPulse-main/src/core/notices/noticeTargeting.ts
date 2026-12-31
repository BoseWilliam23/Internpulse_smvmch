import { AuthUser } from '../auth/authUser';

export type NoticeAudience = 'all' | 'students' | 'mentors';

export interface NoticeRecipientTarget {
  id: string;
  label: string;
  role: 'student' | 'mentor';
  email?: string;
}

const RECIPIENT_MARKER_PREFIX = '[[RECIPIENTS:';
const RECIPIENT_MARKER_REGEX = /\n*\[\[RECIPIENTS:([^\]]+)\]\]\s*$/;

export function encodeNoticeRecipients(
  message: string,
  recipients: NoticeRecipientTarget[]
): string {
  const clean = message.trim();
  if (!recipients || recipients.length === 0) return clean;
  const payload = recipients.map((r) => ({
    id: r.id.trim(),
    label: r.label.trim(),
    ...(r.email ? { email: r.email.trim().toLowerCase() } : {}),
  }));
  return `${clean}\n\n${RECIPIENT_MARKER_PREFIX}${JSON.stringify(payload)}]]`;
}

export function parseNoticeRecipients(rawMessage: string): {
  cleanMessage: string;
  recipientIds: string[];
  recipientLabels: string[];
} {
  const text = String(rawMessage || '');
  const match = text.match(RECIPIENT_MARKER_REGEX);
  if (!match) {
    return { cleanMessage: text, recipientIds: [], recipientLabels: [] };
  }

  const cleanMessage = text.replace(RECIPIENT_MARKER_REGEX, '').trimEnd();
  try {
    const parsed = JSON.parse(match[1]);
    if (!Array.isArray(parsed)) {
      return { cleanMessage, recipientIds: [], recipientLabels: [] };
    }
    const ids: string[] = [];
    const labels: string[] = [];
    for (const item of parsed) {
      if (item && typeof item === 'object') {
        if (item.id) ids.push(String(item.id).trim().toLowerCase());
        if (item.email) ids.push(String(item.email).trim().toLowerCase());
        if (item.label) labels.push(String(item.label).trim());
      }
    }
    return { cleanMessage, recipientIds: ids, recipientLabels: labels };
  } catch {
    return { cleanMessage, recipientIds: [], recipientLabels: [] };
  }
}

export function isNoticeVisibleToUser(
  notice: { target_audience: NoticeAudience; message: string },
  user: AuthUser,
  canManage = false
): boolean {
  if (canManage || user.role === 'hod' || user.role === 'admin' || user.role === 'super_admin') {
    return true;
  }

  const { recipientIds } = parseNoticeRecipients(notice.message);
  if (recipientIds.length > 0) {
    const userTokens = [user.id, user.studentId, user.mentorId, user.email]
      .filter(Boolean)
      .map((v) => String(v).trim().toLowerCase());
    const targetSet = new Set(recipientIds);
    return userTokens.some((t) => targetSet.has(t));
  }

  if (user.role === 'student') {
    return notice.target_audience === 'all' || notice.target_audience === 'students';
  }
  if (user.role === 'mentor') {
    return notice.target_audience === 'all' || notice.target_audience === 'mentors';
  }
  return false;
}
