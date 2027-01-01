import React, { useState, useEffect } from 'react';
import { X, Save, Eye, EyeOff, Lock, Mail, UserCheck, AlertCircle } from 'lucide-react';
import { MentorRecord, StudentRecord } from '../../data/initialData';
import { AuthUser } from '../../core/auth/authUser';
import { authService } from '../../core/auth/authService';
import { internshipRepository } from '../../core/repository/internshipRepository';

interface HodEditStudentModalProps {
  isOpen: boolean;
  student: StudentRecord;
  currentUser: AuthUser;
  mentors: MentorRecord[];
  onClose: () => void;
  onSaved: () => void;
}

const ACADEMIC_YEARS = ['1st Year', '2nd Year', '3rd Year', '4th Year', 'Internship'];

export const HodEditStudentModal: React.FC<HodEditStudentModalProps> = ({
  isOpen,
  student,
  currentUser,
  mentors,
  onClose,
  onSaved,
}) => {
  const [studentName, setStudentName] = useState(student.studentName || '');
  const [email, setEmail] = useState(student.email || '');
  const [password, setPassword] = useState('');
  const [showPassword, setShowPassword] = useState(false);
  const [phone, setPhone] = useState(student.phone || '');
  const [departmentCode, setDepartmentCode] = useState(student.departmentCode || student.dept || 'ALLIED');
  const [year, setYear] = useState(student.year || student.academicYear || '3rd Year');
  const [batchName, setBatchName] = useState(student.batchName || '');
  const [mentorId, setMentorId] = useState(student.mentorId || '');
  const [company, setCompany] = useState(student.company || 'SMVMCH');
  const [role, setRole] = useState(student.role || 'Intern');
  const [accountStatus, setAccountStatus] = useState<'active' | 'inactive'>(
    student.accountStatus === 'inactive' || student.accountStatus === 'suspended' ? 'inactive' : 'active'
  );
  const [isSaving, setIsSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    setStudentName(student.studentName || '');
    setEmail(student.email || '');
    setPassword('');
    setPhone(student.phone || '');
    setDepartmentCode(student.departmentCode || student.dept || 'ALLIED');
    setYear(student.year || student.academicYear || '3rd Year');
    setBatchName(student.batchName || '');
    setMentorId(student.mentorId || '');
    setCompany(student.company || 'SMVMCH');
    setRole(student.role || 'Intern');
    setAccountStatus(
      student.accountStatus === 'inactive' || student.accountStatus === 'suspended' ? 'inactive' : 'active'
    );
    setError(null);
  }, [student]);

  if (!isOpen) return null;

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);

    const cleanName = studentName.trim();
    const cleanEmail = email.trim().toLowerCase();
    if (!cleanName) {
      setError('Student full name is required.');
      return;
    }
    if (!cleanEmail || !cleanEmail.includes('@')) {
      setError('Please enter a valid email address.');
      return;
    }
    if (password.length > 0 && password.length < 8) {
      setError('New password must be at least 8 characters.');
      return;
    }

    const selectedMentor = mentors.find((m) => m.id === mentorId);
    const cleanDept = departmentCode.trim().toUpperCase() || student.departmentCode;

    setIsSaving(true);
    try {
      const updateRes = await authService.updateProvisionedAccount({
        email: cleanEmail,
        previousEmail: student.email,
        password: password.length >= 8 ? password : undefined,
        role: 'student',
        fullName: cleanName,
        phone: phone.trim() || undefined,
        departmentCode: cleanDept,
        studentId: student.studentId,
        mentorId: selectedMentor?.id || '',
        batchName: batchName.trim() || undefined,
      });

      if (!updateRes.success) {
        setError(updateRes.message || 'Failed to update student login credentials.');
        setIsSaving(false);
        return;
      }

      const updatedStudent: StudentRecord = {
        ...student,
        studentName: cleanName,
        email: cleanEmail,
        phone: phone.trim() || undefined,
        departmentCode: cleanDept,
        dept: cleanDept,
        academicYear: year,
        year,
        batchName: batchName.trim() || undefined,
        mentorId: selectedMentor?.id || '',
        mentor: selectedMentor?.name || 'Unassigned',
        mentorEmail: selectedMentor?.email || '',
        company: company.trim() || 'SMVMCH',
        role: role.trim() || 'Intern',
        accountStatus,
      };

      await internshipRepository.saveStudent(updatedStudent, currentUser);
      onSaved();
      onClose();
    } catch (err: any) {
      setError(err?.message || 'Failed to update student details.');
    } finally {
      setIsSaving(false);
    }
  };

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center p-3 sm:p-4 bg-black/50 overflow-y-auto">
      <div className="bg-white w-full max-w-lg max-h-[90dvh] overflow-y-auto rounded-2xl border border-neutral-200 shadow-xl">
        <div className="px-5 py-4 border-b border-neutral-200 flex items-center justify-between gap-3">
          <div className="flex items-center gap-2.5 min-w-0">
            <div className="w-8 h-8 rounded-lg bg-[#3A4482] text-white flex items-center justify-center shrink-0">
              <UserCheck className="w-4 h-4" />
            </div>
            <div className="min-w-0">
              <h3 className="text-sm font-bold text-neutral-900 truncate">
                Edit Student ({student.studentId})
              </h3>
              <p className="text-[11px] text-neutral-500 truncate">
                Update student profile details and login credentials
              </p>
            </div>
          </div>
          <button
            type="button"
            onClick={onClose}
            className="p-1.5 rounded-lg text-neutral-400 hover:text-neutral-700 hover:bg-neutral-100"
          >
            <X className="w-4 h-4" />
          </button>
        </div>

        <form onSubmit={handleSubmit} className="p-5 space-y-3.5 text-xs">
          {error && (
            <div className="p-2.5 rounded-lg bg-rose-50 border border-rose-200 text-rose-800 flex items-center gap-2">
              <AlertCircle className="w-4 h-4 shrink-0" />
              <span>{error}</span>
            </div>
          )}

          <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
            <div className="sm:col-span-2">
              <label className="block font-semibold text-neutral-700 mb-1">
                Student Full Name *
              </label>
              <input
                type="text"
                value={studentName}
                onChange={(e) => setStudentName(e.target.value)}
                placeholder="Enter full name"
                autoComplete="off"
                required
                className="w-full px-3 py-2 rounded-lg border border-neutral-200 focus:outline-none focus:border-[#3A4482]"
              />
            </div>

            <div>
              <label className="block font-semibold text-neutral-700 mb-1">
                Login Email *
              </label>
              <div className="relative">
                <Mail className="w-3.5 h-3.5 text-neutral-400 absolute left-3 top-2.5" />
                <input
                  type="email"
                  value={email}
                  onChange={(e) => setEmail(e.target.value)}
                  placeholder="Enter email address"
                  autoComplete="off"
                  required
                  className="w-full pl-8 pr-3 py-2 rounded-lg border border-neutral-200 focus:outline-none focus:border-[#3A4482]"
                />
              </div>
            </div>

            <div>
              <label className="block font-semibold text-neutral-700 mb-1">
                New Password (optional)
              </label>
              <div className="relative">
                <Lock className="w-3.5 h-3.5 text-neutral-400 absolute left-3 top-2.5" />
                <input
                  type={showPassword ? 'text' : 'password'}
                  value={password}
                  onChange={(e) => setPassword(e.target.value)}
                  placeholder="Leave blank to keep current"
                  autoComplete="new-password"
                  className="w-full pl-8 pr-8 py-2 rounded-lg border border-neutral-200 focus:outline-none focus:border-[#3A4482]"
                />
                <button
                  type="button"
                  onClick={() => setShowPassword(!showPassword)}
                  className="absolute right-2.5 top-2 text-neutral-400 hover:text-neutral-600"
                >
                  {showPassword ? <EyeOff className="w-3.5 h-3.5" /> : <Eye className="w-3.5 h-3.5" />}
                </button>
              </div>
            </div>

            <div>
              <label className="block font-semibold text-neutral-700 mb-1">Phone</label>
              <input
                type="text"
                value={phone}
                onChange={(e) => setPhone(e.target.value)}
                placeholder="Enter phone number"
                autoComplete="off"
                className="w-full px-3 py-2 rounded-lg border border-neutral-200 focus:outline-none focus:border-[#3A4482]"
              />
            </div>

            <div>
              <label className="block font-semibold text-neutral-700 mb-1">Department / Program</label>
              <input
                type="text"
                value={departmentCode}
                onChange={(e) => setDepartmentCode(e.target.value.toUpperCase())}
                placeholder="Enter department code"
                autoComplete="off"
                className="w-full px-3 py-2 rounded-lg border border-neutral-200 font-mono focus:outline-none focus:border-[#3A4482]"
              />
            </div>

            <div>
              <label className="block font-semibold text-neutral-700 mb-1">Year</label>
              <select
                value={year}
                onChange={(e) => setYear(e.target.value)}
                className="w-full px-3 py-2 rounded-lg border border-neutral-200 bg-white focus:outline-none focus:border-[#3A4482]"
              >
                {ACADEMIC_YEARS.map((y) => (
                  <option key={y} value={y}>
                    {y}
                  </option>
                ))}
              </select>
            </div>

            <div>
              <label className="block font-semibold text-neutral-700 mb-1">Batch / Program</label>
              <input
                type="text"
                value={batchName}
                onChange={(e) => setBatchName(e.target.value)}
                placeholder="Enter batch name"
                autoComplete="off"
                className="w-full px-3 py-2 rounded-lg border border-neutral-200 focus:outline-none focus:border-[#3A4482]"
              />
            </div>

            <div>
              <label className="block font-semibold text-neutral-700 mb-1">Assigned Mentor</label>
              <select
                value={mentorId}
                onChange={(e) => setMentorId(e.target.value)}
                className="w-full px-3 py-2 rounded-lg border border-neutral-200 bg-white focus:outline-none focus:border-[#3A4482]"
              >
                <option value="">Unassigned</option>
                {mentors.map((m) => (
                  <option key={m.id} value={m.id}>
                    {m.name} ({m.id})
                  </option>
                ))}
              </select>
            </div>

            <div>
              <label className="block font-semibold text-neutral-700 mb-1">Account Status</label>
              <select
                value={accountStatus}
                onChange={(e) => setAccountStatus(e.target.value as 'active' | 'inactive')}
                className="w-full px-3 py-2 rounded-lg border border-neutral-200 bg-white focus:outline-none focus:border-[#3A4482]"
              >
                <option value="active">Active</option>
                <option value="inactive">Inactive</option>
              </select>
            </div>

            <div>
              <label className="block font-semibold text-neutral-700 mb-1">Organization</label>
              <input
                type="text"
                value={company}
                onChange={(e) => setCompany(e.target.value)}
                placeholder="Enter organization"
                autoComplete="off"
                className="w-full px-3 py-2 rounded-lg border border-neutral-200 focus:outline-none focus:border-[#3A4482]"
              />
            </div>

            <div>
              <label className="block font-semibold text-neutral-700 mb-1">Internship Role</label>
              <input
                type="text"
                value={role}
                onChange={(e) => setRole(e.target.value)}
                placeholder="Enter role"
                autoComplete="off"
                className="w-full px-3 py-2 rounded-lg border border-neutral-200 focus:outline-none focus:border-[#3A4482]"
              />
            </div>
          </div>

          <div className="pt-3 border-t border-neutral-100 flex items-center justify-end gap-2">
            <button
              type="button"
              onClick={onClose}
              className="px-4 py-2 rounded-lg border border-neutral-200 text-neutral-700 font-medium hover:bg-neutral-50"
            >
              Cancel
            </button>
            <button
              type="submit"
              disabled={isSaving}
              className="px-4 py-2 rounded-lg bg-[#3A4482] hover:bg-[#2D3566] disabled:opacity-60 text-white font-semibold inline-flex items-center gap-1.5"
            >
              <Save className="w-3.5 h-3.5" />
              <span>{isSaving ? 'Saving...' : 'Save Changes'}</span>
            </button>
          </div>
        </form>
      </div>
    </div>
  );
};
