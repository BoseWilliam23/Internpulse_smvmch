import React, { useMemo, useState } from 'react';
import { MentorRecord, StudentRecord } from '../../data/initialData';

interface HodAnalyticsChartsProps {
  students: StudentRecord[];
  mentors: MentorRecord[];
  attendanceRate: number;
  geofenceComplianceRate?: number;
}

// Strict institutional monochrome + brand accent palette (no gradients, no rainbow colors)
const BRAND_BLUE = '#3A4482';
const BRAND_BLUE_SOFT = '#6D76A8';
const BRAND_GOLD = '#DBA328';
const NEUTRAL_MID = '#94A3B8';

interface StatusItem {
  label: string;
  value: number;
  color: string;
}

const MinimalDonut: React.FC<{
  segments: StatusItem[];
  total: number;
}> = ({ segments, total }) => {
  const [hovered, setHovered] = useState<string | null>(null);
  const radius = 58;
  const strokeWidth = 10;
  const circumference = 2 * Math.PI * radius;

  let offsetAcc = 0;
  const activeSeg = segments.find((s) => s.label === hovered) || null;
  const centerValue = activeSeg ? activeSeg.value : total;
  const centerLabel = activeSeg
    ? `${total > 0 ? Math.round((activeSeg.value / total) * 100) : 0}% of total`
    : 'Total Interns';

  return (
    <div className="flex flex-col sm:flex-row items-center gap-6">
      <div className="relative w-36 h-36 shrink-0">
        <svg viewBox="0 0 144 144" className="w-full h-full -rotate-90">
          <circle
            cx="72"
            cy="72"
            r={radius}
            fill="none"
            stroke="#F1F5F9"
            strokeWidth={strokeWidth}
          />
          {total > 0 &&
            segments
              .filter((s) => s.value > 0)
              .map((seg) => {
                const dash = (seg.value / total) * circumference;
                const gap = Math.min(2, dash * 0.15);
                const currentOffset = -offsetAcc;
                offsetAcc += dash;
                const isDimmed = hovered !== null && hovered !== seg.label;
                return (
                  <circle
                    key={seg.label}
                    cx="72"
                    cy="72"
                    r={radius}
                    fill="none"
                    stroke={seg.color}
                    strokeWidth={hovered === seg.label ? strokeWidth + 3 : strokeWidth}
                    strokeDasharray={`${Math.max(0, dash - gap)} ${circumference}`}
                    strokeDashoffset={currentOffset}
                    strokeLinecap="round"
                    style={{
                      opacity: isDimmed ? 0.35 : 1,
                      transition: 'all 180ms ease',
                      cursor: 'pointer',
                    }}
                    onMouseEnter={() => setHovered(seg.label)}
                    onMouseLeave={() => setHovered(null)}
                  />
                );
              })}
        </svg>
        <div className="absolute inset-0 flex flex-col items-center justify-center text-center pointer-events-none px-3">
          <span className="text-2xl font-semibold tracking-tight text-neutral-900 tabular-nums leading-none">
            {centerValue}
          </span>
          <span className="text-[11px] text-neutral-500 mt-1 leading-tight">{centerLabel}</span>
        </div>
      </div>

      <div className="flex-1 w-full divide-y divide-neutral-100 text-xs">
        {segments.map((seg) => {
          const pct = total > 0 ? Math.round((seg.value / total) * 100) : 0;
          const isActive = hovered === seg.label;
          return (
            <div
              key={seg.label}
              onMouseEnter={() => setHovered(seg.label)}
              onMouseLeave={() => setHovered(null)}
              className={`flex items-center justify-between gap-3 py-2 px-1.5 rounded-lg transition-colors cursor-default ${
                isActive ? 'bg-neutral-50' : ''
              }`}
            >
              <div className="flex items-center gap-2.5 min-w-0">
                <span
                  className="w-2 h-2 rounded-full shrink-0"
                  style={{ backgroundColor: seg.color }}
                />
                <span className="text-neutral-700 font-medium truncate">{seg.label}</span>
              </div>
              <div className="flex items-center gap-3 shrink-0 tabular-nums">
                <span className="font-semibold text-neutral-900">{seg.value}</span>
                <span className="text-neutral-400 w-9 text-right">{pct}%</span>
              </div>
            </div>
          );
        })}
      </div>
    </div>
  );
};

const ThinRingMetric: React.FC<{
  value: number;
  label: string;
  caption: string;
  accent?: string;
}> = ({ value, label, caption, accent = BRAND_BLUE }) => {
  const clamped = Math.max(0, Math.min(100, Math.round(value)));
  const r = 34;
  const c = 2 * Math.PI * r;
  const dash = (clamped / 100) * c;

  return (
    <div className="flex flex-col items-center justify-center py-2.5 sm:py-3 px-1.5 sm:px-2 rounded-xl border border-neutral-100 bg-neutral-50/40 min-w-0">
      <div className="relative w-16 h-16 sm:w-20 sm:h-20">
        <svg viewBox="0 0 80 80" className="w-full h-full -rotate-90">
          <circle cx="40" cy="40" r={r} fill="none" stroke="#E5E7EB" strokeWidth="5" />
          <circle
            cx="40"
            cy="40"
            r={r}
            fill="none"
            stroke={accent}
            strokeWidth="5"
            strokeDasharray={`${dash} ${c}`}
            strokeLinecap="round"
            style={{ transition: 'stroke-dasharray 400ms ease' }}
          />
        </svg>
        <div className="absolute inset-0 flex items-center justify-center">
          <span className="text-sm sm:text-base font-semibold tracking-tight text-neutral-900 tabular-nums">
            {clamped}%
          </span>
        </div>
      </div>
      <span className="text-[11px] sm:text-xs font-medium text-neutral-800 mt-1.5 sm:mt-2 truncate max-w-full">{label}</span>
      <span className="text-[10px] sm:text-[11px] text-neutral-400 mt-0.5 tabular-nums truncate max-w-full">{caption}</span>
    </div>
  );
};

export const HodAnalyticsCharts: React.FC<HodAnalyticsChartsProps> = ({
  students,
  mentors,
  attendanceRate,
  geofenceComplianceRate = 100,
}) => {
  const [selectedDept, setSelectedDept] = useState<string | null>(null);

  const statusSegments: StatusItem[] = useMemo(() => {
    const onTrack = students.filter(
      (s) =>
        s.status === 'onTrack' ||
        s.status === 'inProgress' ||
        s.status === 'registered' ||
        (s.status as string) === 'active'
    ).length;
    const completed = students.filter((s) => s.status === 'completed').length;
    const delayed = students.filter(
      (s) => s.status === 'delayed' || s.status === 'blocked'
    ).length;
    const inactive = students.filter((s) => s.status === 'inactive').length;
    return [
      { label: 'Active / On Track', value: onTrack, color: BRAND_BLUE },
      { label: 'Completed', value: completed, color: BRAND_BLUE_SOFT },
      { label: 'Delayed / Blocked', value: delayed, color: BRAND_GOLD },
      { label: 'Inactive', value: inactive, color: NEUTRAL_MID },
    ];
  }, [students]);

  const departmentBreakdown = useMemo(() => {
    const counts = new Map<string, number>();
    for (const s of students) {
      const code = (s.departmentCode || s.dept || 'ALLIED').toUpperCase();
      counts.set(code, (counts.get(code) || 0) + 1);
    }
    return Array.from(counts.entries())
      .map(([code, count]) => ({ code, count }))
      .sort((a, b) => b.count - a.count);
  }, [students]);

  const maxDept = Math.max(1, ...departmentBreakdown.map((d) => d.count));

  const progressBuckets = useMemo(() => {
    const buckets = [
      { label: '0–24%', min: 0, max: 24, count: 0, opacity: 0.35 },
      { label: '25–49%', min: 25, max: 49, count: 0, opacity: 0.55 },
      { label: '50–74%', min: 50, max: 74, count: 0, opacity: 0.78 },
      { label: '75–100%', min: 75, max: 100, count: 0, opacity: 1 },
    ];
    for (const s of students) {
      const p = Math.max(0, Math.min(100, Math.round(Number(s.progress) || 0)));
      const bucket = buckets.find((b) => p >= b.min && p <= b.max);
      if (bucket) bucket.count++;
    }
    return buckets;
  }, [students]);

  const maxBucket = Math.max(1, ...progressBuckets.map((b) => b.count));

  const assignedCount = students.filter(
    (s) => Boolean(s.mentorId && s.mentorId.trim())
  ).length;
  const assignedPct =
    students.length > 0 ? Math.round((assignedCount / students.length) * 100) : 0;

  return (
    <div className="space-y-5">
      {/* Row 1: Status Ring + Clean Key Metrics */}
      <div className="grid grid-cols-1 lg:grid-cols-12 gap-5">
        <div className="lg:col-span-6 bg-white rounded-2xl p-5 border border-neutral-200/80">
          <div className="flex items-center justify-between mb-4">
            <div>
              <h4 className="text-sm font-semibold text-neutral-900">Intern Status</h4>
              <p className="text-[11px] text-neutral-400 mt-0.5">Hover any slice to inspect</p>
            </div>
            <span className="text-[11px] font-medium text-neutral-500 tabular-nums">
              {students.length} enrolled
            </span>
          </div>
          <MinimalDonut segments={statusSegments} total={students.length} />
        </div>

        <div className="lg:col-span-6 bg-white rounded-2xl p-5 border border-neutral-200/80 flex flex-col justify-between">
          <div className="mb-4">
            <h4 className="text-sm font-semibold text-neutral-900">Compliance Overview</h4>
            <p className="text-[11px] text-neutral-400 mt-0.5">Core institutional indicators</p>
          </div>
          <div className="grid grid-cols-3 gap-2 sm:gap-3">
            <ThinRingMetric
              value={attendanceRate}
              label="Attendance"
              caption="Verified"
              accent={BRAND_BLUE}
            />
            <ThinRingMetric
              value={geofenceComplianceRate}
              label="Geofence"
              caption="In-bounds"
              accent={BRAND_BLUE}
            />
            <ThinRingMetric
              value={assignedPct}
              label="Assigned"
              caption={`${assignedCount}/${students.length}`}
              accent={BRAND_GOLD}
            />
          </div>
        </div>
      </div>

      {/* Row 2: Department Headcount + Progress Distribution */}
      <div className="grid grid-cols-1 lg:grid-cols-12 gap-5">
        <div className="lg:col-span-7 bg-white rounded-2xl p-5 border border-neutral-200/80">
          <div className="flex items-center justify-between mb-4">
            <div>
              <h4 className="text-sm font-semibold text-neutral-900">Department Headcount</h4>
              <p className="text-[11px] text-neutral-400 mt-0.5">
                {selectedDept
                  ? `Highlighting ${selectedDept} — click again to reset`
                  : `${departmentBreakdown.length} active departments`}
              </p>
            </div>
            <span className="text-[11px] font-medium text-neutral-500 tabular-nums">
              {students.length} total
            </span>
          </div>

          {departmentBreakdown.length === 0 ? (
            <p className="text-xs text-neutral-400 py-8 text-center">No student data available.</p>
          ) : (
            <div className="space-y-2.5">
              {departmentBreakdown.map((dept, idx) => {
                const widthPct = Math.max(3, Math.round((dept.count / maxDept) * 100));
                const share =
                  students.length > 0 ? Math.round((dept.count / students.length) * 100) : 0;
                const isSelected = selectedDept === dept.code;
                const isDimmed = selectedDept !== null && !isSelected;
                const barColor = idx === 0 ? BRAND_GOLD : BRAND_BLUE;
                return (
                  <button
                    key={dept.code}
                    type="button"
                    onClick={() => setSelectedDept(isSelected ? null : dept.code)}
                    className={`w-full text-left group transition-opacity ${
                      isDimmed ? 'opacity-40' : 'opacity-100'
                    }`}
                  >
                    <div className="flex items-center gap-3 text-xs">
                      <span className="w-14 font-semibold text-neutral-800 shrink-0">
                        {dept.code}
                      </span>
                      <div className="flex-1 h-2 bg-neutral-100 rounded-full overflow-hidden">
                        <div
                          className="h-full rounded-full transition-all duration-300"
                          style={{ width: `${widthPct}%`, backgroundColor: barColor }}
                        />
                      </div>
                      <span className="w-16 text-right tabular-nums text-neutral-700 font-medium shrink-0">
                        {dept.count}{' '}
                        <span className="text-neutral-400 font-normal">({share}%)</span>
                      </span>
                    </div>
                  </button>
                );
              })}
            </div>
          )}
        </div>

        <div className="lg:col-span-5 bg-white rounded-2xl p-5 border border-neutral-200/80 flex flex-col">
          <div className="mb-4">
            <h4 className="text-sm font-semibold text-neutral-900">Progress Distribution</h4>
            <p className="text-[11px] text-neutral-400 mt-0.5">Interns grouped by completion</p>
          </div>
          <div className="flex-1 flex items-end justify-between gap-4 min-h-[172px] pt-4 border-b border-neutral-100 pb-2">
            {progressBuckets.map((b) => {
              const heightPct = b.count === 0 ? 2 : Math.max(8, Math.round((b.count / maxBucket) * 100));
              return (
                <div key={b.label} className="flex-1 flex flex-col items-center h-full justify-end">
                  <span className="text-xs font-semibold text-neutral-900 tabular-nums mb-1.5">
                    {b.count}
                  </span>
                  <div className="w-full max-w-[40px] h-28 flex items-end">
                    <div
                      className="w-full rounded-t-md transition-all duration-300"
                      style={{
                        height: `${heightPct}%`,
                        backgroundColor: BRAND_BLUE,
                        opacity: b.opacity,
                      }}
                    />
                  </div>
                </div>
              );
            })}
          </div>
          <div className="flex items-center justify-between gap-4 pt-2">
            {progressBuckets.map((b) => (
              <span key={b.label} className="flex-1 text-center text-[11px] text-neutral-500 tabular-nums">
                {b.label}
              </span>
            ))}
          </div>
        </div>
      </div>

      {/* Row 3: Mentor Load Track */}
      <div className="bg-white rounded-2xl p-5 border border-neutral-200/80">
        <div className="flex items-center justify-between mb-4">
          <div>
            <h4 className="text-sm font-semibold text-neutral-900">Mentor Capacity</h4>
            <p className="text-[11px] text-neutral-400 mt-0.5">Assigned interns vs limit</p>
          </div>
          <span className="text-[11px] font-medium text-neutral-500 tabular-nums">
            {mentors.length} mentor{mentors.length === 1 ? '' : 's'}
          </span>
        </div>

        {mentors.length === 0 ? (
          <p className="text-xs text-neutral-400 py-4 text-center">No mentors added yet.</p>
        ) : (
          <div className="space-y-4">
            {mentors.map((m) => {
              const capacity = Math.max(1, m.capacity || 15);
              const liveAssigned = students.filter(
                (s) =>
                  (s.mentorId && s.mentorId.trim().toLowerCase() === m.id.trim().toLowerCase()) ||
                  (s.mentor && s.mentor.trim().toLowerCase() === m.name.trim().toLowerCase())
              ).length;
              const assigned = liveAssigned > 0 ? liveAssigned : m.assignedStudentsCount || 0;
              const pct = Math.min(100, Math.round((assigned / capacity) * 100));
              const fillColor = pct >= 85 ? BRAND_GOLD : BRAND_BLUE;
              return (
                <div key={m.id} className="space-y-1.5">
                  <div className="flex items-baseline justify-between gap-3 text-xs">
                    <div className="min-w-0 truncate">
                      <span className="font-semibold text-neutral-900">{m.name}</span>
                      <span className="text-neutral-400 ml-2 font-mono text-[11px]">{m.id}</span>
                    </div>
                    <span className="tabular-nums text-neutral-700 font-medium shrink-0">
                      {assigned} / {capacity}
                      <span className="text-neutral-400 font-normal ml-1.5">({pct}%)</span>
                    </span>
                  </div>
                  <div className="relative w-full h-2.5 bg-neutral-100 rounded-full overflow-hidden">
                    {/* Subtle quartile tick marks */}
                    <span className="absolute top-0 bottom-0 left-1/4 w-px bg-white/80 z-10" />
                    <span className="absolute top-0 bottom-0 left-1/2 w-px bg-white/80 z-10" />
                    <span className="absolute top-0 bottom-0 left-3/4 w-px bg-white/80 z-10" />
                    <div
                      className="h-full rounded-full transition-all duration-300"
                      style={{
                        width: `${Math.max(assigned > 0 ? 2 : 0, pct)}%`,
                        backgroundColor: fillColor,
                      }}
                    />
                  </div>
                </div>
              );
            })}
          </div>
        )}
      </div>
    </div>
  );
};
