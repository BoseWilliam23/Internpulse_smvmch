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
    const authHeader = req.headers.authorization;
    if (!authHeader?.startsWith('Bearer ')) {
      res.status(401).json({ data: null, error: { message: 'Authentication required.' } });
      return;
    }
    const adminClient = createClient(SUPABASE_URL, serviceKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });
    const { data: callerAuth } = await adminClient.auth.getUser(authHeader.slice(7).trim());
    if (!callerAuth?.user) {
      res.status(401).json({ data: null, error: { message: 'Invalid token.' } });
      return;
    }
    const { data: callerProfile } = await adminClient
      .from('profiles')
      .select('role')
      .eq('id', callerAuth.user.id)
      .maybeSingle();
    if (!callerProfile || !['hod', 'admin', 'super_admin', 'platform_super_admin'].includes(callerProfile.role)) {
      res.status(403).json({ data: null, error: { message: 'HOD or Admin privileges required.' } });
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

    // Locate target profile securely
    let targetProfile: { id: string; role: string; email: string | null } | null = null;
    if (studentId) {
      const { data } = await adminClient.from('profiles').select('id, role, email').eq('student_id', studentId).maybeSingle();
      if (data) targetProfile = data;
    }
    if (!targetProfile && mentorId && !studentId) {
      const { data } = await adminClient.from('profiles').select('id, role, email').eq('mentor_id', mentorId).maybeSingle();
      if (data) targetProfile = data;
    }
    if (!targetProfile && previousEmail) {
      const { data } = await adminClient.from('profiles').select('id, role, email').ilike('email', previousEmail).maybeSingle();
      if (data) targetProfile = data;
    }
    if (!targetProfile && email) {
      const { data } = await adminClient.from('profiles').select('id, role, email').ilike('email', email).maybeSingle();
      if (data) targetProfile = data;
    }

    if (!targetProfile) {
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

    const { error: profErr } = await adminClient.from('profiles').update(profileUpdate).eq('id', targetProfile.id);
    if (profErr) {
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
    const authHeader = req.headers.authorization;
    if (!authHeader?.startsWith('Bearer ')) {
      res.status(401).json({ data: null, error: { message: 'Authentication required.' } });
      return;
    }
    const adminClient = createClient(SUPABASE_URL, serviceKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });
    const { data: callerAuth } = await adminClient.auth.getUser(authHeader.slice(7).trim());
    if (!callerAuth?.user) {
      res.status(401).json({ data: null, error: { message: 'Invalid token.' } });
      return;
    }
    const { data: callerProfile } = await adminClient
      .from('profiles')
      .select('role')
      .eq('id', callerAuth.user.id)
      .maybeSingle();
    if (!callerProfile || !['hod', 'admin', 'super_admin', 'platform_super_admin'].includes(callerProfile.role)) {
      res.status(403).json({ data: null, error: { message: 'HOD or Admin privileges required.' } });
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
