import * as XLSX from 'xlsx';

export type AhsAnomalyCode =
  | 'COLUMN_INVERSION_SUSPECTED'
  | 'DUPLICATE_IN_WORKBOOK'
  | 'IDENTIFIER_FORMAT_WARNING'
  | 'MISSING_IDENTIFIER';

export interface AhsAnomaly {
  code: AhsAnomalyCode;
  severity: 'warning' | 'error';
  message: string;
}

export interface AhsParsedStudentRow {
  sourceRowNumber: number;
  serialNumber: string;
  registerNumber: string;
  enrollmentNumber: string;
  name: string;
  courseName: string;
  departmentCode: string;
  postingArea: string;
  postingTiming: string;
  isSharedDepartmentPosting: boolean;
  username: string;
  loginEmail: string;
  isDuplicateInWorkbook: boolean;
  duplicateOfRow?: number;
  anomalies: AhsAnomaly[];
}

export interface AhsDepartmentSummary {
  departmentCode: string;
  courseName: string;
  totalRows: number;
  uniqueStudents: number;
  duplicateRows: number;
  postingAreas: string[];
  postingTimings: string[];
}

export interface AhsWorkbookParseResult {
  isAhsMultiSectionWorkbook: boolean;
  totalSpreadsheetRows: number;
  totalStudentRows: number;
  uniqueStudentCount: number;
  duplicateRowsCount: number;
  anomalyCount: number;
  departments: AhsDepartmentSummary[];
  rows: AhsParsedStudentRow[];
  exceptionReport: Array<{
    sourceRowNumber: number;
    departmentCode: string;
    registerNumber: string;
    enrollmentNumber: string;
    name: string;
    anomalies: AhsAnomaly[];
  }>;
}

const COURSE_TO_DEPT_CODE: Array<{ pattern: RegExp; code: string }> = [
  { pattern: /critical\s*care/i, code: 'CCT' },
  { pattern: /cardiac\s*lab/i, code: 'CLT' },
  { pattern: /cardiac\s*perfusion/i, code: 'CPT' },
  { pattern: /emergency\s*medicine/i, code: 'EMT' },
  { pattern: /medical\s*lab/i, code: 'MLT' },
  { pattern: /operation\s*theatre|anesthesia/i, code: 'OTAT' },
  { pattern: /radiography|imaging/i, code: 'RIT' },
  { pattern: /neuro\s*care/i, code: 'NCT' },
  { pattern: /hematology|blood\s*banking/i, code: 'HBBT' },
  { pattern: /renal\s*dialysis/i, code: 'RDT' },
  { pattern: /reproductive\s*medicine|embryology/i, code: 'RMCE' },
];

export function resolveAhsDepartmentCode(courseName: string): string {
  const clean = courseName.trim();
  for (const entry of COURSE_TO_DEPT_CODE) {
    if (entry.pattern.test(clean)) {
      return entry.code;
    }
  }
  const tokens = clean
    .replace(/^b\.?sc\.?\s*(in\s*)?/i, '')
    .split(/[^a-zA-Z0-9]+/)
    .filter((t) => t.length > 0 && !['and', 'of', 'in', 'the', 'technology'].includes(t.toLowerCase()));
  if (tokens.length === 0) return 'ALLIED';
  return tokens
    .map((t) => t[0].toUpperCase())
    .join('')
    .slice(0, 8);
}

function normalizeMultiline(val: unknown): string {
  if (val === null || val === undefined) return '';
  return String(val)
    .split(/\r?\n/)
    .map((line) => line.replace(/\s+/g, ' ').trim())
    .filter(Boolean)
    .join(', ');
}

function getRawCellText(sheet: XLSX.WorkSheet, r: number, c: number): string {
  const addr = XLSX.utils.encode_cell({ r, c });
  const cell = sheet[addr];
  if (!cell || cell.v === undefined || cell.v === null) return '';
  return String(cell.v);
}

/**
 * Parses a multi-section AHS Internship Posting & Timing Schedule Excel workbook,
 * preserving merged posting areas/timings and flagging anomalies without mutating original identifiers.
 */
export function parseAhsScheduleWorkbook(
  data: Buffer | Uint8Array | ArrayBuffer,
  institutionDomain = 'smvmch.ac.in'
): AhsWorkbookParseResult {
  const buf = data instanceof ArrayBuffer ? new Uint8Array(data) : data;
  const workbook = XLSX.read(buf, { type: 'array' });
  const firstSheetName = workbook.SheetNames[0];
  if (!firstSheetName) {
    return {
      isAhsMultiSectionWorkbook: false,
      totalSpreadsheetRows: 0,
      totalStudentRows: 0,
      uniqueStudentCount: 0,
      duplicateRowsCount: 0,
      anomalyCount: 0,
      departments: [],
      rows: [],
      exceptionReport: [],
    };
  }

  const sheet = workbook.Sheets[firstSheetName];
  const ref = sheet['!ref'];
  if (!ref) {
    return {
      isAhsMultiSectionWorkbook: false,
      totalSpreadsheetRows: 0,
      totalStudentRows: 0,
      uniqueStudentCount: 0,
      duplicateRowsCount: 0,
      anomalyCount: 0,
      departments: [],
      rows: [],
      exceptionReport: [],
    };
  }

  const range = XLSX.utils.decode_range(ref);
  const merges: XLSX.Range[] = sheet['!merges'] ?? [];

  // Map every cell (r,c) -> merge range if it belongs to a merge
  const mergeMap = new Map<string, XLSX.Range>();
  for (const m of merges) {
    for (let mr = m.s.r; mr <= m.e.r; mr++) {
      for (let mc = m.s.c; mc <= m.e.c; mc++) {
        mergeMap.set(`${mr}:${mc}`, m);
      }
    }
  }

  const getMergedValue = (r: number, c: number): { value: string; isMergedChild: boolean; merge?: XLSX.Range } => {
    const m = mergeMap.get(`${r}:${c}`);
    if (!m) {
      return { value: getRawCellText(sheet, r, c), isMergedChild: false };
    }
    const topLeft = getRawCellText(sheet, m.s.r, m.s.c);
    return {
      value: topLeft,
      isMergedChild: r !== m.s.r || c !== m.s.c,
      merge: m,
    };
  };

  let headerBlocksFound = 0;
  for (let r = range.s.r; r <= range.e.r; r++) {
    const colA = normalizeMultiline(getRawCellText(sheet, r, 0));
    const colB = normalizeMultiline(getRawCellText(sheet, r, 1));
    if (/^s\.?\s*no\.?$/i.test(colA) && /register\s*no/i.test(colB)) {
      headerBlocksFound++;
    }
  }

  if (headerBlocksFound === 0) {
    return {
      isAhsMultiSectionWorkbook: false,
      totalSpreadsheetRows: range.e.r - range.s.r + 1,
      totalStudentRows: 0,
      uniqueStudentCount: 0,
      duplicateRowsCount: 0,
      anomalyCount: 0,
      departments: [],
      rows: [],
      exceptionReport: [],
    };
  }

  let currentCourse = '';
  let currentDeptCode = 'ALLIED';
  let inTable = false;

  const parsedRows: AhsParsedStudentRow[] = [];
  const seenRegisterMap = new Map<string, number>(); // upper(regNo) -> first sourceRowNumber
  const deptMap = new Map<
    string,
    {
      courseName: string;
      totalRows: number;
      uniqueRegs: Set<string>;
      duplicateRows: number;
      postingAreas: Set<string>;
      postingTimings: Set<string>;
    }
  >();

  for (let r = range.s.r; r <= range.e.r; r++) {
    const excelRowNum = r + 1;
    const rawA = getRawCellText(sheet, r, 0);
    const colA = normalizeMultiline(rawA);
    const colB = normalizeMultiline(getRawCellText(sheet, r, 1));
    const colC = normalizeMultiline(getRawCellText(sheet, r, 2));
    const colD = normalizeMultiline(getRawCellText(sheet, r, 3));

    // Skip blank separator rows
    if (!colA && !colB && !colC && !colD) {
      continue;
    }

    // Detect table header row ("S.NO | Register No. | Enrollment No. | Name | ...")
    if (/^s\.?\s*no\.?$/i.test(colA) && /register\s*no/i.test(colB)) {
      inTable = true;
      continue;
    }

    // Detect department / course section heading (e.g. "B.Sc Critical Care Technology")
    if (/^b\.?\s*sc/i.test(colA) && !colB && !colC && !colD) {
      currentCourse = colA;
      currentDeptCode = resolveAhsDepartmentCode(currentCourse);
      inTable = false;
      continue;
    }

    if (!inTable) {
      continue;
    }

    // Skip vertical merge continuation rows for the student identity columns (e.g. A42:A43, A94:A95)
    const regMerge = mergeMap.get(`${r}:1`);
    const nameMerge = mergeMap.get(`${r}:3`);
    if ((regMerge && r > regMerge.s.r) || (nameMerge && r > nameMerge.s.r)) {
      continue;
    }

    if (!colB && !colC && !colD) {
      continue;
    }

    // Collect posting area across all rows spanned by this student's identity merge (e.g. rows 42 & 43 for HARIHARAN M)
    const rowSpanEnd = Math.max(regMerge?.e.r ?? r, nameMerge?.e.r ?? r);
    const postingAreaParts: string[] = [];
    let isSharedArea = false;

    for (let sr = r; sr <= rowSpanEnd; sr++) {
      const areaCell = getMergedValue(sr, 4);
      const areaClean = normalizeMultiline(areaCell.value);
      if (areaClean && !postingAreaParts.includes(areaClean)) {
        postingAreaParts.push(areaClean);
      }
      if (areaCell.merge && areaCell.merge.e.r > rowSpanEnd) {
        isSharedArea = true;
      }
    }

    const timingCell = getMergedValue(r, 5);
    const postingTiming = normalizeMultiline(timingCell.value);
    const isSharedTiming = Boolean(timingCell.merge && timingCell.merge.e.r > rowSpanEnd);

    const registerNumber = colB;
    const enrollmentNumber = colC;
    const studentName = colD;
    const anomalies: AhsAnomaly[] = [];

    if (!registerNumber) {
      anomalies.push({
        code: 'MISSING_IDENTIFIER',
        severity: 'error',
        message: `Row ${excelRowNum}: Missing Register No. for student "${studentName}".`,
      });
    }

    // Flag Cardiac Perfusion Technology column inversion without mutating original values
    if (/^\d{5,8}$/.test(registerNumber) && /[A-Za-z]/.test(enrollmentNumber)) {
      anomalies.push({
        code: 'COLUMN_INVERSION_SUSPECTED',
        severity: 'warning',
        message: `Row ${excelRowNum} (${currentDeptCode}): Register No. "${registerNumber}" is numeric while Enrollment No. "${enrollmentNumber}" is alphanumeric (possible column swap; original values preserved).`,
      });
    }

    // Flag lookalike letter-O in place of 0 (e.g., U23NCTOO2)
    if (/[A-Za-z]{2,}OO\d/i.test(registerNumber)) {
      anomalies.push({
        code: 'IDENTIFIER_FORMAT_WARNING',
        severity: 'warning',
        message: `Row ${excelRowNum}: Register No. "${registerNumber}" contains letters "OO" where digits "00" are expected (preserved verbatim).`,
      });
    }

    const regKey = registerNumber.toUpperCase();
    const firstRow = regKey ? seenRegisterMap.get(regKey) : undefined;
    const isDuplicateInWorkbook = firstRow !== undefined;

    if (isDuplicateInWorkbook) {
      anomalies.push({
        code: 'DUPLICATE_IN_WORKBOOK',
        severity: 'warning',
        message: `Row ${excelRowNum} (${currentDeptCode}): Repeated Register No. "${registerNumber}" (${studentName}) — already listed on Row ${firstRow}.`,
      });
    } else if (regKey) {
      seenRegisterMap.set(regKey, excelRowNum);
    }

    const username = regKey || `ROW${excelRowNum}`;
    const loginEmail = `${username.toLowerCase().replace(/[^a-z0-9._-]/g, '')}@${institutionDomain}`;
    const postingArea = postingAreaParts.join(', ');

    parsedRows.push({
      sourceRowNumber: excelRowNum,
      serialNumber: colA,
      registerNumber,
      enrollmentNumber,
      name: studentName,
      courseName: currentCourse,
      departmentCode: currentDeptCode,
      postingArea,
      postingTiming,
      isSharedDepartmentPosting: isSharedArea || isSharedTiming,
      username,
      loginEmail,
      isDuplicateInWorkbook,
      duplicateOfRow: firstRow,
      anomalies,
    });

    const deptAgg = deptMap.get(currentDeptCode) ?? {
      courseName: currentCourse,
      totalRows: 0,
      uniqueRegs: new Set<string>(),
      duplicateRows: 0,
      postingAreas: new Set<string>(),
      postingTimings: new Set<string>(),
    };
    deptAgg.totalRows++;
    if (isDuplicateInWorkbook) {
      deptAgg.duplicateRows++;
    } else if (regKey) {
      deptAgg.uniqueRegs.add(regKey);
    }
    if (postingArea) deptAgg.postingAreas.add(postingArea);
    if (postingTiming) deptAgg.postingTimings.add(postingTiming);
    deptMap.set(currentDeptCode, deptAgg);
  }

  const departments: AhsDepartmentSummary[] = Array.from(deptMap.entries()).map(
    ([departmentCode, agg]) => ({
      departmentCode,
      courseName: agg.courseName,
      totalRows: agg.totalRows,
      uniqueStudents: agg.uniqueRegs.size,
      duplicateRows: agg.duplicateRows,
      postingAreas: Array.from(agg.postingAreas),
      postingTimings: Array.from(agg.postingTimings),
    })
  );

  const exceptionReport = parsedRows
    .filter((row) => row.anomalies.length > 0)
    .map((row) => ({
      sourceRowNumber: row.sourceRowNumber,
      departmentCode: row.departmentCode,
      registerNumber: row.registerNumber,
      enrollmentNumber: row.enrollmentNumber,
      name: row.name,
      anomalies: row.anomalies,
    }));

  return {
    isAhsMultiSectionWorkbook: true,
    totalSpreadsheetRows: range.e.r - range.s.r + 1,
    totalStudentRows: parsedRows.length,
    uniqueStudentCount: seenRegisterMap.size,
    duplicateRowsCount: parsedRows.filter((r) => r.isDuplicateInWorkbook).length,
    anomalyCount: exceptionReport.length,
    departments,
    rows: parsedRows,
    exceptionReport,
  };
}
