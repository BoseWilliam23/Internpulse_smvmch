import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import dotenv from 'dotenv';
import express, { Express, Request, Response } from 'express';
import { createClient } from '@supabase/supabase-js';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
export const appRoot = fs.existsSync(path.join(__dirname, 'package.json'))
  ? __dirname
  : path.resolve(__dirname, '..');

dotenv.config({ path: path.join(appRoot, '.env') });
dotenv.config({ path: path.resolve(appRoot, '..', '.env.local') });

const SUPABASE_URL =
  process.env.VITE_SUPABASE_URL?.trim() ||
  process.env.SUPABASE_URL?.trim() ||
  'https://ydigmtvjmutskcfnjxhh.supabase.co';
const SUPABASE_ANON_KEY =
  process.env.VITE_SUPABASE_ANON_KEY?.trim() ||
  process.env.SUPABASE_ANON_KEY?.trim() ||
  'sb_publishable_TtCu-0WvtO8IwNbMNPMX0Q_v-HmEEiT';

function isAllowedCorsOrigin(origin: string | undefined): boolean {
  if (!origin) return false;
  const configured = (process.env.CORS_ALLOWED_ORIGINS || '')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean);
  const allowedDefaults = [
    'https://internpulse-main-production.up.railway.app',
    SUPABASE_URL,
    ...configured,
  ];
  if (allowedDefaults.includes(origin)) return true;
  if (/^https?:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/i.test(origin)) return true;
  return false;
}

const PRIVILEGED_ADMIN_ROLES = new Set([
  'hod',
  'admin',
  'super_admin',
  'platform_super_admin',
  'dean',
  'principal',
  'department_head',
]);

function createCallerClient(authHeader: string) {
  return createClient(SUPABASE_URL, SUPABASE_ANON_KEY, {
    auth: { autoRefreshToken: false, persistSession: false },
    global: { headers: { Authorization: authHeader } },
  });
}

async function verifyHodOrAdminCaller(
  adminClient: any,
  authHeader: string | undefined
): Promise<{ status: number; message: string; callerClient?: any } | null> {
  if (!authHeader?.startsWith('Bearer ')) {
    return { status: 401, message: 'Authentication required.' };
  }
  const { data: callerAuth } = await adminClient.auth.getUser(authHeader.slice(7).trim());
  if (!callerAuth?.user) {
    return { status: 401, message: 'Invalid token.' };
  }

  const callerClient = createCallerClient(authHeader);

  const metaRoles = [
    callerAuth.user.app_metadata?.role,
    callerAuth.user.user_metadata?.role,
  ]
    .filter(Boolean)
    .map((r) => String(r).trim().toLowerCase());

  if (metaRoles.some((r) => PRIVILEGED_ADMIN_ROLES.has(r))) {
    return null;
  }

  let { data: callerProfile } = await callerClient
    .from('profiles')
    .select('role')
    .eq('id', callerAuth.user.id)
    .maybeSingle();

  if (!callerProfile && callerAuth.user.email) {
    const byEmail = await callerClient
      .from('profiles')
      .select('role')
      .ilike('email', callerAuth.user.email)
      .maybeSingle();
    callerProfile = byEmail.data;
  }

  const profileRole = callerProfile?.role ? String(callerProfile.role).trim().toLowerCase() : '';
  if (!profileRole || !PRIVILEGED_ADMIN_ROLES.has(profileRole)) {
    return { status: 403, message: 'HOD or Admin privileges required.' };
  }

  return null;
}

export function createApiApp(): Express {
  const app = express();
  app.set('trust proxy', 1);
  app.disable('x-powered-by');
  app.use(express.json({ limit: '10mb' }));

  app.use((req: Request, res: Response, next) => {
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.setHeader('X-Frame-Options', 'DENY');
    res.setHeader('Referrer-Policy', 'strict-origin-when-cross-origin');
    res.setHeader('Permissions-Policy', 'geolocation=(self), camera=(self), microphone=()');
    if (process.env.NODE_ENV === 'production') {
      res.setHeader('Strict-Transport-Security', 'max-age=31536000; includeSubDomains');
    }

    const origin = req.headers.origin;
    if (origin && isAllowedCorsOrigin(origin)) {
      res.setHeader('Access-Control-Allow-Origin', origin);
      res.setHeader('Vary', 'Origin');
    }
    res.setHeader('Access-Control-Allow-Methods', 'GET,POST,PATCH,PUT,DELETE,OPTIONS');
    res.setHeader('Access-Control-Allow-Headers', 'Content-Type, Authorization');
    if (req.method === 'OPTIONS') {
      res.status(204).end();
      return;
    }
    next();
  });

  app.get('/livez', (_req: Request, res: Response) => {
    res.status(200).json({ status: 'ok', service: 'internpulse-smvmch', database: 'supabase' });
  });

  app.get('/api/health', async (_req: Request, res: Response) => {
    const start = Date.now();
    try {
      const checkRes = await fetch(`${SUPABASE_URL}/rest/v1/institutions?select=id&limit=1`, {
        headers: {
          apikey: SUPABASE_ANON_KEY,
          Authorization: `Bearer ${SUPABASE_ANON_KEY}`,
        },
      });
      const ok = checkRes.ok;
      res.status(ok ? 200 : 503).json({
        status: ok ? 'UP' : 'DOWN',
        provider: 'supabase',
        institution: 'SMVMCH',
        database: { ok, latencyMs: Date.now() - start, httpStatus: checkRes.status },
        timestamp: new Date().toISOString(),
      });
    } catch (err) {
      res.status(503).json({
        status: 'DOWN',
        provider: 'supabase',
        institution: 'SMVMCH',
        database: { ok: false, latencyMs: Date.now() - start, error: String(err) },
        timestamp: new Date().toISOString(),
      });
    }
  });

  // Optional Supabase Admin user management when SUPABASE_SERVICE_ROLE_KEY is configured
  app.patch('/api/auth/admin/user', async (req: Request, res: Response) => {
    const serviceKey = process.env.SUPABASE_SERVICE_ROLE_KEY?.trim();
    if (!serviceKey) {
      res.status(501).json({ data: null, error: { message: 'SUPABASE_SERVICE_ROLE_KEY is not configured.' } });
      return;
    }
    const adminClient = createClient(SUPABASE_URL, serviceKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });
    const authErrResp = await verifyHodOrAdminCaller(adminClient, req.headers.authorization);
    if (authErrResp) {
      res.status(authErrResp.status).json({ data: null, error: { message: authErrResp.message } });
      return;
    }

    const body = req.body || {};
    const email = body.email ? String(body.email).trim().toLowerCase() : '';
    const previousEmail = body.previousEmail ? String(body.previousEmail).trim().toLowerCase() : '';
    const password = body.password ? String(body.password) : '';
    const fullName = body.fullName ? String(body.fullName).trim() : undefined;
    const phone = body.phone !== undefined ? (body.phone ? String(body.phone).trim() : null) : undefined;
    const departmentCode = body.departmentCode ? String(body.departmentCode).trim().toUpperCase() : undefined;
    const studentId = body.studentId ? String(body.studentId).trim() : undefined;
    const mentorId = body.mentorId !== undefined ? (body.mentorId ? String(body.mentorId).trim() : null) : undefined;
    const batchName = body.batchName !== undefined ? (body.batchName ? String(body.batchName).trim() : null) : undefined;

    if (password && password.length < 8) {
      res.status(400).json({ data: null, error: { message: 'Password must be at least 8 characters.' } });
      return;
    }

    const callerClient = createCallerClient(req.headers.authorization!);

    // Locate target profile securely using authenticated callerClient + GoTrue admin listUsers fallback
    let targetProfile: { id: string; role: string; email: string | null } | null = null;
    if (studentId) {
      const { data } = await callerClient
        .from('profiles')
        .select('id, role, email')
        .ilike('student_id', studentId)
        .maybeSingle();
      if (data) targetProfile = data;
    }
    if (!targetProfile && mentorId && !studentId) {
      const { data } = await callerClient
        .from('profiles')
        .select('id, role, email')
        .ilike('mentor_id', mentorId)
        .maybeSingle();
      if (data) targetProfile = data;
    }
    if (!targetProfile && previousEmail) {
      const { data } = await callerClient.from('profiles').select('id, role, email').ilike('email', previousEmail).maybeSingle();
      if (data) targetProfile = data;
    }
    if (!targetProfile && email) {
      const { data } = await callerClient.from('profiles').select('id, role, email').ilike('email', email).maybeSingle();
      if (data) targetProfile = data;
    }

    let matchedStudentRow: { profile_id?: string | null; email?: string | null; student_id?: string | null; register_number?: string | null } | null = null;
    if (studentId) {
      const { data: sRow } = await callerClient
        .from('students')
        .select('profile_id, email, student_id, register_number')
        .or(`student_id.ilike.${studentId},register_number.ilike.${studentId}`)
        .limit(1)
        .maybeSingle();
      if (sRow) matchedStudentRow = sRow;
    }

    if (!targetProfile && matchedStudentRow?.profile_id) {
      const { data } = await callerClient
        .from('profiles')
        .select('id, role, email')
        .eq('id', matchedStudentRow.profile_id)
        .maybeSingle();
      targetProfile = data || {
        id: matchedStudentRow.profile_id,
        role: 'student',
        email: matchedStudentRow.email || previousEmail || email || null,
      };
    }
    if (!targetProfile && matchedStudentRow?.email) {
      const { data } = await callerClient
        .from('profiles')
        .select('id, role, email')
        .ilike('email', matchedStudentRow.email)
        .maybeSingle();
      if (data) targetProfile = data;
    }
    if (!targetProfile) {
      const candidateEmails = new Set(
        [previousEmail, email, matchedStudentRow?.email?.trim().toLowerCase()].filter(Boolean) as string[]
      );
      const { data: listData } = await adminClient.auth.admin.listUsers({ page: 1, perPage: 1000 });
      const foundAuthUser = listData?.users?.find((u: any) => {
        const uEmail = (u.email || '').trim().toLowerCase();
        if (uEmail && candidateEmails.has(uEmail)) return true;
        const metaSid = (u.user_metadata?.studentId || u.user_metadata?.student_id || '').toString().trim().toUpperCase();
        if (studentId && metaSid && metaSid === studentId.toUpperCase()) return true;
        const metaMid = (u.user_metadata?.mentorId || u.user_metadata?.mentor_id || '').toString().trim().toUpperCase();
        return Boolean(mentorId && !studentId && metaMid && metaMid === mentorId.toUpperCase());
      });
      if (foundAuthUser) {
        targetProfile = {
          id: foundAuthUser.id,
          role: String(foundAuthUser.user_metadata?.role || body.role || 'student').toLowerCase(),
          email: foundAuthUser.email ?? null,
        };
      }
    }

    if (!targetProfile) {
      // If updating a student record that exists in `students` without an auth/profile row:
      if (matchedStudentRow) {
        if (password && email) {
          const { data: created, error: createErr } = await adminClient.auth.admin.createUser({
            email,
            password,
            email_confirm: true,
            user_metadata: {
              role: 'student',
              student_id: studentId,
              ...(fullName ? { full_name: fullName } : {}),
              ...(departmentCode ? { department_code: departmentCode } : {}),
            },
          });
          if (createErr || !created?.user) {
            res.status(400).json({ data: null, error: { message: createErr?.message || 'Failed to provision student login.' } });
            return;
          }
          res.json({ data: { updatedUserId: created.user.id, createdAuthUser: true }, error: null });
          return;
        }
        res.json({ data: { updatedUserId: null, skippedProfileUpdate: true }, error: null });
        return;
      }
      if (mentorId && !studentId) {
        const { data: mRow } = await callerClient
          .from('mentors')
          .select('mentor_id')
          .ilike('mentor_id', mentorId)
          .limit(1)
          .maybeSingle();
        if (mRow) {
          if (password && email) {
            const { data: created, error: createErr } = await adminClient.auth.admin.createUser({
              email,
              password,
              email_confirm: true,
              user_metadata: {
                role: 'mentor',
                mentor_id: mentorId,
                ...(fullName ? { full_name: fullName } : {}),
                ...(departmentCode ? { department_code: departmentCode } : {}),
              },
            });
            if (createErr || !created?.user) {
              res.status(400).json({ data: null, error: { message: createErr?.message || 'Failed to provision mentor login.' } });
              return;
            }
            res.json({ data: { updatedUserId: created.user.id, createdAuthUser: true }, error: null });
            return;
          }
          res.json({ data: { updatedUserId: null, skippedProfileUpdate: true }, error: null });
          return;
        }
      }
      res.status(404).json({ data: null, error: { message: 'User profile not found for update.' } });
      return;
    }
    if (!['student', 'mentor'].includes(targetProfile.role)) {
      res.status(403).json({ data: null, error: { message: 'Only student and mentor accounts can be updated here.' } });
      return;
    }

    const authUpdate: Record<string, any> = {};
    if (email && email !== (targetProfile.email || '').toLowerCase()) authUpdate.email = email;
    if (password) authUpdate.password = password;
    if (fullName || departmentCode) {
      authUpdate.user_metadata = {
        ...(fullName ? { full_name: fullName } : {}),
        ...(departmentCode ? { department_code: departmentCode } : {}),
      };
    }

    if (Object.keys(authUpdate).length > 0) {
      const { error: authErr } = await adminClient.auth.admin.updateUserById(targetProfile.id, authUpdate);
      if (authErr) {
        res.status(400).json({ data: null, error: { message: authErr.message } });
        return;
      }
    }

    const profileUpdate: Record<string, any> = { updated_at: new Date().toISOString() };
    if (email) profileUpdate.email = email;
    if (fullName) profileUpdate.full_name = fullName;
    if (phone !== undefined) profileUpdate.phone = phone;
    if (departmentCode) profileUpdate.department_code = departmentCode;
    if (mentorId !== undefined) profileUpdate.mentor_id = mentorId;
    if (batchName !== undefined) profileUpdate.batch_name = batchName;

    const { error: profErr } = await callerClient.from('profiles').update(profileUpdate).eq('id', targetProfile.id);
    if (profErr && profErr.code !== '42501') {
      res.status(400).json({ data: null, error: { message: profErr.message } });
      return;
    }

    res.json({ data: { updatedUserId: targetProfile.id }, error: null });
  });

  app.delete('/api/auth/admin/user', async (req: Request, res: Response) => {
    const serviceKey = process.env.SUPABASE_SERVICE_ROLE_KEY?.trim();
    if (!serviceKey) {
      res.status(501).json({ data: null, error: { message: 'SUPABASE_SERVICE_ROLE_KEY is not configured.' } });
      return;
    }
    const adminClient = createClient(SUPABASE_URL, serviceKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });
    const authErrResp = await verifyHodOrAdminCaller(adminClient, req.headers.authorization);
    if (authErrResp) {
      res.status(authErrResp.status).json({ data: null, error: { message: authErrResp.message } });
      return;
    }
    const userId = req.body?.userId ? String(req.body.userId).trim() : '';
    if (!userId) {
      res.status(400).json({ data: null, error: { message: 'userId is required.' } });
      return;
    }
    const { error } = await adminClient.auth.admin.deleteUser(userId);
    if (error) {
      res.status(400).json({ data: null, error: { message: error.message } });
      return;
    }
    res.json({ data: { deletedUserId: userId }, error: null });
  });

  return app;
}

export function attachStaticSpa(app: Express): void {
  const distDir = path.join(appRoot, 'dist');
  if (fs.existsSync(distDir)) {
    app.use(express.static(distDir));
    app.get('*', (req: Request, res: Response, next) => {
      if (req.path.startsWith('/api/')) {
        next();
        return;
      }
      res.sendFile(path.join(distDir, 'index.html'));
    });
  }
}

const isEntrypoint =
  process.argv[1] &&
  (path.resolve(process.argv[1]) === __filename || path.resolve(process.argv[1]).endsWith('server.js'));

if (isEntrypoint) {
  const port = Number(process.env.PORT || 3000);
  const app = createApiApp();
  attachStaticSpa(app);

  app.listen(port, '0.0.0.0', () => {
    console.log(`[InternPulse SMVMCH] Supabase-backed Web Server listening on http://0.0.0.0:${port}`);
  });
}
