import fs from 'node:fs';
import path from 'node:path';
import { describe, it, expect } from 'vitest';
import { parseAhsScheduleWorkbook } from '../../onboarding/ahsScheduleParser';
import { studentOnboardingService } from '../../onboarding/studentOnboardingService';
import { AuthUser } from '../authUser';

const REAL_WORKBOOK_PATH = 'C:\\Users\\Dhina\\Downloads\\AHS INTERNSHIP STUDENTS POSTING AND TIMING SCHEDULE.xlsx';

const hodUser: AuthUser = {
  id: 'hod-smvmch-01',
  name: 'Dr. HOD SMVMCH',
  email: 'hod@smvmch.ac.in',
  role: 'hod',
  dept: 'ALLIED',
  departmentCode: 'ALLIED',
  institutionId: 'a0000000-0000-0000-0000-000000000001',
  college: 'SMVMCH',
  isActive: true,
};

const studentUser: AuthUser = {
  id: 'stu-smvmch-01',
  name: 'V.ABINAYA',
  email: '23ucct001@smvmch.ac.in',
  role: 'student',
  studentId: '23UCCT001',
  dept: 'CCT',
  departmentCode: 'CCT',
  institutionId: 'a0000000-0000-0000-0000-000000000001',
  college: 'SMVMCH',
  isActive: true,
};

describe('AHS Internship Schedule Workbook Import & Student Provisioning', () => {
  const hasRealFile = fs.existsSync(REAL_WORKBOOK_PATH);

  it.skipIf(!hasRealFile)(
    'parses all 126 rows, 11 departments, 87 student rows, 85 unique students, and detects CPT & EMT anomalies',
    () => {
      const buf = fs.readFileSync(REAL_WORKBOOK_PATH);
      const parsed = parseAhsScheduleWorkbook(buf, 'smvmch.ac.in');

      expect(parsed.isAhsMultiSectionWorkbook).toBe(true);
      expect(parsed.totalSpreadsheetRows).toBe(126);
      expect(parsed.departments.length).toBe(11);
      expect(parsed.totalStudentRows).toBe(87);
      expect(parsed.uniqueStudentCount).toBe(85);
      expect(parsed.duplicateRowsCount).toBe(2);

      // Verify exact department counts
      const countByDept = Object.fromEntries(
        parsed.departments.map((d) => [d.departmentCode, d.totalRows])
      );
      expect(countByDept).toEqual({
        CCT: 12,
        CLT: 16,
        CPT: 3,
        EMT: 10,
        MLT: 14,
        OTAT: 10,
        RIT: 9,
        NCT: 4,
        HBBT: 1,
        RDT: 5,
        RMCE: 3,
      });

      // Verify merged posting areas & timings propagated (e.g. 23UCCT002)
      const cct2 = parsed.rows.find((r) => r.registerNumber === '23UCCT002');
      expect(cct2?.name).toBe('M.ANBARASAN');
      expect(cct2?.username).toBe('23UCCT002');
      expect(cct2?.loginEmail).toBe('23ucct002@smvmch.ac.in');
      expect(cct2?.postingArea).toContain('ICU');
      expect(cct2?.postingTiming).toContain('8.30 AM');

      // Verify Cardiac Perfusion Technology merged multi-row student (HARIHARAN M) & column inversion warning
      const cpt1 = parsed.rows.find((r) => r.name === 'HARIHARAN M');
      expect(cpt1?.registerNumber).toBe('230164'); // preserved verbatim
      expect(cpt1?.enrollmentNumber).toBe('23UCPT006'); // preserved verbatim
      expect(cpt1?.postingArea).toBe('CTVS OT, ICU');
      expect(cpt1?.anomalies.some((a) => a.code === 'COLUMN_INVERSION_SUSPECTED')).toBe(true);

      // Verify Emergency Medicine Technology duplicate detection (23UEMT001, 23UEMT002)
      const emtDups = parsed.rows.filter((r) => r.departmentCode === 'EMT' && r.isDuplicateInWorkbook);
      expect(emtDups.map((d) => d.registerNumber)).toEqual(['23UEMT001', '23UEMT002']);

      // Verify Neuro Care Technology lookalike letter-O warning preserved verbatim
      const nct2 = parsed.rows.find((r) => r.registerNumber === 'U23NCTOO2');
      expect(nct2?.anomalies.some((a) => a.code === 'IDENTIFIER_FORMAT_WARNING')).toBe(true);

      // Verify Renal Dialysis split timings (rows 1-2 vs rows 3-5)
      const rdt1 = parsed.rows.find((r) => r.registerNumber === '23URDT001');
      const rdt3 = parsed.rows.find((r) => r.registerNumber === '23URDT003');
      expect(rdt1?.postingTiming).toContain('8.30AM');
      expect(rdt3?.postingTiming).toContain('1.30PM');
    }
  );

  it.skipIf(!hasRealFile)(
    'enforces HOD approval, rejects unauthorized callers, skips duplicates, and excludes passwords from CSV report',
    async () => {
      const buf = fs.readFileSync(REAL_WORKBOOK_PATH);
      const parsed = parseAhsScheduleWorkbook(buf, 'smvmch.ac.in');

      // 1. Student cannot provision accounts
      await expect(
        studentOnboardingService.provisionAhsScheduleBatch(
          parsed,
          { hodApproved: true, createAuthAccounts: false, dryRun: true },
          studentUser
        )
      ).rejects.toThrow();

      // 2. Requires explicit HOD approval
      await expect(
        studentOnboardingService.provisionAhsScheduleBatch(
          parsed,
          { hodApproved: false, createAuthAccounts: false, dryRun: true },
          hodUser
        )
      ).rejects.toThrow(/approval/i);

      // 3. Dry-run provisioning succeeds and skips duplicate EMT rows
      const secretTempPw = 'TempInitPass#99';
      const report = await studentOnboardingService.provisionAhsScheduleBatch(
        parsed,
        {
          hodApproved: true,
          createAuthAccounts: true,
          temporaryPassword: secretTempPw,
          tempPasswordExpiryDays: 7,
          dryRun: true,
        },
        hodUser
      );

      expect(report.totalStudentRows).toBe(87);
      expect(report.uniqueStudents).toBe(85);
      expect(report.duplicatesDetected).toBe(2);
      expect(report.accountsCreated + report.existingAccountsUpdated).toBe(85);

      // 4. CSV report must NEVER contain the temporary password
      const csv = studentOnboardingService.generateProvisioningReportCsv(report);
      expect(csv).toContain('23UCCT001');
      expect(csv).toContain('23ucct001@smvmch.ac.in');
      expect(csv).not.toContain(secretTempPw);
    }
  );
});
