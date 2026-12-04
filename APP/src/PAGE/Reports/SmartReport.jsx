import { Fragment, useCallback, useEffect, useMemo, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import {
  FiArrowLeft,
  FiBarChart2,
  FiBookOpen,
  FiCalendar,
  FiCheckCircle,
  FiChevronDown,
  FiDownload,
  FiFileText,
  FiRefreshCw,
  FiUsers,
} from 'react-icons/fi';
import api from '../../utils/api';
import styles from './Reports.module.css';

const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December'];

const ymd = (date) => {
  const d = new Date(date);
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
};

const parse = (value) => {
  const d = new Date(value);
  return Number.isNaN(d.getTime()) ? null : d;
};

const fullDate = (value) => {
  const d = parse(value);
  return d ? `${String(d.getDate()).padStart(2, '0')} ${MONTHS[d.getMonth()]} ${d.getFullYear()}` : String(value || '');
};

const shortDate = (value) => {
  const d = parse(value);
  return d ? `${String(d.getDate()).padStart(2, '0')} ${MONTHS[d.getMonth()].slice(0, 3)}` : String(value || '');
};

const weekday = (value) => {
  const d = parse(value);
  return d ? ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][(d.getDay() + 6) % 7] : '';
};

const rangeFor = (period, anchor) => {
  const d = new Date(anchor);
  d.setHours(0, 0, 0, 0);
  if (period === 'day') return [d, d];
  if (period === 'week') {
    const monday = new Date(d);
    monday.setDate(d.getDate() - ((d.getDay() + 6) % 7));
    const sunday = new Date(monday);
    sunday.setDate(monday.getDate() + 6);
    return [monday, sunday];
  }
  return [new Date(d.getFullYear(), d.getMonth(), 1), new Date(d.getFullYear(), d.getMonth() + 1, 0)];
};

const rangeLabel = (period, anchor) => {
  const [from, to] = rangeFor(period, anchor);
  if (period === 'day') return fullDate(from);
  if (period === 'week') return `${shortDate(from)} - ${shortDate(to)} ${to.getFullYear()}`;
  return `${MONTHS[from.getMonth()]} ${from.getFullYear()}`;
};

const rateColor = (rate) => (rate >= 85 ? '#2e7d32' : rate >= 70 ? '#b26a00' : '#c62828');

const imageDataUri = (raw) => {
  const value = String(raw || '');
  if (!value) return '';
  if (value.startsWith('data:')) return value;
  const mime = value.startsWith('iVBOR') ? 'image/png'
    : value.startsWith('/9j/') ? 'image/jpeg'
      : value.startsWith('R0lGOD') ? 'image/gif'
        : value.startsWith('UklGR') ? 'image/webp'
          : 'image/jpeg';
  return `data:${mime};base64,${value}`;
};

const SmartReport = () => {
  const navigate = useNavigate();
  const [tab, setTab] = useState('attendance');
  const [classes, setClasses] = useState([]);
  const [subjectsClassMap, setSubjectsClassMap] = useState([]);
  const [termCount, setTermCount] = useState(2);
  const [error, setError] = useState('');

  // Attendance
  const [attendanceClass, setAttendanceClass] = useState('');
  const [attendancePeriod, setAttendancePeriod] = useState('week');
  const [attendanceAnchor, setAttendanceAnchor] = useState(new Date());
  const [attendance, setAttendance] = useState(null);
  const [attendanceLoading, setAttendanceLoading] = useState(false);
  const [openStudent, setOpenStudent] = useState(null);

  // Marks
  const [markClass, setMarkClass] = useState('');
  const [markSubject, setMarkSubject] = useState('');
  const [markTerm, setMarkTerm] = useState('1');
  const [markReports, setMarkReports] = useState([]);
  const [markMode, setMarkMode] = useState('list');
  const [marksLoading, setMarksLoading] = useState(false);
  const [attendanceFilter, setAttendanceFilter] = useState('all');
  const [attendanceSearch, setAttendanceSearch] = useState('');
  const [ranking, setRanking] = useState(null);
  const [openMarkStudent, setOpenMarkStudent] = useState(null);

  // Homework
  const [homeworkClass, setHomeworkClass] = useState('');
  const [homeworkFrom, setHomeworkFrom] = useState('');
  const [homeworkTo, setHomeworkTo] = useState('');
  const [homework, setHomework] = useState([]);
  const [homeworkLoading, setHomeworkLoading] = useState(false);
  const [openHomework, setOpenHomework] = useState(null);
  const [homeworkDetail, setHomeworkDetail] = useState(null);

  useEffect(() => {
    let alive = true;
    (async () => {
      try {
        const [classesRes, mapRes, configRes] = await Promise.all([
          api.get('/mark-list/classes'),
          api.get('/mark-list/subjects-classes'),
          api.get('/mark-list/config'),
        ]);
        if (!alive) return;
        const raw = classesRes.data;
        const list = (Array.isArray(raw) ? raw : raw?.classes || []).map((c) =>
          typeof c === 'object' ? (c.class_name || c.name || c.id) : c).filter(Boolean);
        setClasses(list);
        setSubjectsClassMap(Array.isArray(mapRes.data) ? mapRes.data : mapRes.data?.mappings || []);
        const count = parseInt(configRes.data?.term_count || configRes.data?.terms, 10);
        setTermCount(Number.isFinite(count) && count > 0 ? count : 2);
        if (list.length) {
          setAttendanceClass((prev) => prev || list[0]);
          setMarkClass((prev) => prev || list[0]);
          setHomeworkClass('');
        }
      } catch (e) {
        if (alive) setError(e?.response?.data?.error || 'Could not load classes');
      }
    })();
    return () => { alive = false; };
  }, []);

  const classSubjects = useMemo(() => {
    const selected = String(markClass || '').toLowerCase();
    const names = subjectsClassMap
      .filter((row) => String(row.class_name || row.className || '').toLowerCase() === selected)
      .map((row) => row.subject_name || row.subjectName)
      .filter(Boolean);
    return [...new Set(names)];
  }, [markClass, subjectsClassMap]);

  const loadAttendance = useCallback(async () => {
    if (!attendanceClass) return;
    const [from, to] = rangeFor(attendancePeriod, attendanceAnchor);
    setAttendanceLoading(true);
    setError('');
    try {
      const [res, rankRes] = await Promise.all([
        api.get('/staff-smart/attendance', {
          params: { className: attendanceClass, from: ymd(from), to: ymd(to) },
        }),
        api.get('/staff-smart/attendance-ranking', {
          params: { from: ymd(from), to: ymd(to) },
        }),
      ]);
      setAttendance(res.data);
      setRanking(rankRes.data || null);
    } catch (e) {
      setAttendance(null);
      setRanking(null);
      setError(e?.response?.data?.error || 'Failed to load attendance report');
    } finally {
      setAttendanceLoading(false);
    }
  }, [attendanceClass, attendancePeriod, attendanceAnchor]);

  const loadMarks = useCallback(async () => {
    if (!markClass) return;
    setMarksLoading(true);
    setError('');
    try {
      const res = await api.get('/staff-smart/marks', {
        params: { className: markClass, termNumber: markTerm },
      });
      const list = res.data?.assignments || [];
      setMarkReports(list);
      const existing = list.filter((item) => item.exists);
      setMarkSubject((current) => {
        if (current && existing.some((item) => item.subjectName === current)) return current;
        return existing[0]?.subjectName || list[0]?.subjectName || '';
      });
    } catch (e) {
      setMarkReports([]);
      setError(e?.response?.data?.error || 'Failed to load mark report');
    } finally {
      setMarksLoading(false);
    }
  }, [markClass, markSubject, markTerm]);

  const loadHomework = useCallback(async () => {
    setHomeworkLoading(true);
    setError('');
    try {
      const res = await api.get('/staff-smart/homework', {
        params: {
          ...(homeworkClass ? { className: homeworkClass } : {}),
          ...(homeworkFrom ? { from: homeworkFrom } : {}),
          ...(homeworkTo ? { to: homeworkTo } : {}),
        },
      });
      setHomework(Array.isArray(res.data?.data) ? res.data.data : []);
    } catch (e) {
      setHomework([]);
      setError(e?.response?.data?.error || 'Failed to load homework report');
    } finally {
      setHomeworkLoading(false);
    }
  }, [homeworkClass, homeworkFrom, homeworkTo]);

  useEffect(() => {
    if (tab === 'attendance') loadAttendance();
  }, [tab, loadAttendance]);

  useEffect(() => {
    if (tab === 'marks') loadMarks();
  }, [tab, loadMarks]);

  useEffect(() => {
    if (tab === 'homework') loadHomework();
  }, [tab, loadHomework]);

  const shiftPeriod = (direction) => {
    const next = new Date(attendanceAnchor);
    if (attendancePeriod === 'day') next.setDate(next.getDate() + direction);
    else if (attendancePeriod === 'week') next.setDate(next.getDate() + 7 * direction);
    else next.setMonth(next.getMonth() + direction);
    setAttendanceAnchor(next);
  };

  const openHomeworkDetail = async (item) => {
    if (openHomework === item.id) {
      setOpenHomework(null);
      setHomeworkDetail(null);
      return;
    }
    setOpenHomework(item.id);
    setHomeworkDetail(null);
    try {
      const res = await api.get(`/staff-smart/homework/${item.id}`);
      setHomeworkDetail(res.data?.data || null);
    } catch (e) {
      setError(e?.response?.data?.error || 'Failed to load homework scores');
    }
  };

  const csv = (filename, headers, rows) => {
    const escape = (v) => `"${String(v ?? '').replace(/"/g, '""')}"`;
    const text = [headers, ...rows].map((row) => row.map(escape).join(',')).join('\n');
    const blob = new Blob([text], { type: 'text/csv;charset=utf-8;' });
    const link = document.createElement('a');
    link.href = URL.createObjectURL(blob);
    link.download = filename;
    link.click();
    URL.revokeObjectURL(link.href);
  };

  const exportActive = () => {
    if (tab === 'attendance' && attendance) {
      csv(`attendance-${attendanceClass}-${attendance.from}-${attendance.to}.csv`,
        ['Student', 'Present', 'Absent', 'Late', 'Permission', 'Marked', 'Rate %', 'Flags'],
        (attendance.students || []).map((s) => [s.name, s.present, s.absent, s.late, s.permission,
          s.totalMarked, Number(s.attendanceRate || 0).toFixed(1), (s.flags || []).join('; ')]));
    } else if (tab === 'marks' && markReport) {
      csv(`marks-${markSubject}-${markClass}-term${markTerm}.csv`,
        ['Student', 'Total', 'Grade', 'Pass', 'Low components'],
        (markReport.students || []).map((s) => [s.studentName, s.total, s.grade, s.passStatus,
          (s.lowComponents || []).join('; ')]));
    } else if (tab === 'homework') {
      csv('homework-report.csv',
        ['Title', 'Class', 'Subject', 'Teacher', 'Date', 'Max', 'Scored', 'Average', 'Zero', 'Low'],
        homework.map((h) => [h.title, h.class_name, h.subject_name, h.teacher_name,
          h.homework_date, h.max_score, h.score_count, h.average_score, h.zero_count, h.low_count]));
    }
  };

  const attendanceTotals = attendance?.totals || {};
  const attendanceDays = attendance?.days || [];
  const attendanceStudents = attendance?.students || [];
  const attendanceRate = Number(attendanceTotals.attendanceRate ||
    (attendanceStudents.length && attendanceTotals.schoolDays
      ? (attendanceTotals.present || 0) / (attendanceStudents.length * attendanceTotals.schoolDays) * 100
      : 0));
  const attendancePossible = attendanceStudents.length * (attendanceTotals.schoolDays || 0);
  const attendanceUnmarked = Math.max(0, attendancePossible -
    (attendanceTotals.present || 0) - (attendanceTotals.absent || 0) -
    (attendanceTotals.late || 0) - (attendanceTotals.permission || 0));
  const maxDay = attendanceDays.reduce((max, day) =>
    Math.max(max, (day.present || 0) + (day.absent || 0) + (day.late || 0) + (day.permission || 0)), 1);

  const markReport = useMemo(
    () => markReports.find((report) => report.subjectName === markSubject) || markReports[0] || null,
    [markReports, markSubject]
  );

  const components = markReport?.components || [];
  const markStudents = [...(markReport?.students || [])].sort((a, b) => {
    if (a.marked !== b.marked) return a.marked ? -1 : 1;
    return Number(a.total || 0) - Number(b.total || 0);
  });
  const markStats = markReport?.stats || {};
  const attendanceVisible = attendanceStudents
    .filter((student) => String(student.name || '').toLowerCase().includes(attendanceSearch.toLowerCase()))
    .filter((student) => {
      if (attendanceFilter === 'all') return true;
      return Number(student[attendanceFilter] || 0) > 0;
    });
  const attendanceCounts = {
    all: attendanceStudents.length,
    present: attendanceStudents.filter((s) => Number(s.present || 0) > 0).length,
    absent: attendanceStudents.filter((s) => Number(s.absent || 0) > 0).length,
    late: attendanceStudents.filter((s) => Number(s.late || 0) > 0).length,
    permission: attendanceStudents.filter((s) => Number(s.permission || 0) > 0).length,
  };

  return (
    <div className={styles.reportPage}>
      <div className={styles.header}>
        <button onClick={() => navigate(-1)} className={styles.backBtn}>
          <FiArrowLeft /> Back
        </button>
        <div className={styles.headerTitle}>
          <FiBarChart2 className={styles.headerIcon} />
          <div>
            <h1>Smart Reports</h1>
            <p>Attendance, mark-list performance and homework — all in one place</p>
          </div>
        </div>
        <div className={styles.headerActions}>
          <button onClick={() => {
            if (tab === 'attendance') loadAttendance();
            else if (tab === 'marks') loadMarks();
            else loadHomework();
          }} className={styles.refreshBtn}>
            <FiRefreshCw /> Refresh
          </button>
          <button onClick={exportActive} className={styles.exportBtn}>
            <FiDownload /> Export CSV
          </button>
        </div>
      </div>

      {error && (
        <div style={{
          margin: '0 24px 16px', padding: '12px 16px', borderRadius: 10,
          background: '#fdecec', color: '#b3261e', fontWeight: 600, fontSize: 13,
        }}>
          {error}
        </div>
      )}

      <div className={styles.tabNavigation} style={{ margin: '0 24px 20px' }}>
        <button className={`${styles.tab} ${tab === 'attendance' ? styles.activeTab : ''}`}
          onClick={() => setTab('attendance')}>
          <FiCheckCircle /> Smart Attendance
        </button>
        <button className={`${styles.tab} ${tab === 'marks' ? styles.activeTab : ''}`}
          onClick={() => setTab('marks')}>
          <FiFileText /> Smart Mark List
        </button>
        <button className={`${styles.tab} ${tab === 'homework' ? styles.activeTab : ''}`}
          onClick={() => setTab('homework')}>
          <FiBookOpen /> Homework Report
        </button>
      </div>

      {tab === 'attendance' && (
        <>
          <div style={{ display: 'flex', flexWrap: 'wrap', gap: 12, margin: '0 24px 16px', alignItems: 'center' }}>
            <select value={attendanceClass} onChange={(e) => setAttendanceClass(e.target.value)}
              style={selectStyle}>
              {classes.map((c) => <option key={c} value={c}>{c}</option>)}
            </select>
            <div style={{ display: 'flex', gap: 6 }}>
              {[['day', 'Day'], ['week', 'Week'], ['month', 'Month']].map(([key, label]) => (
                <button key={key} onClick={() => { setAttendancePeriod(key); setAttendanceAnchor(new Date()); }}
                  style={{
                    ...pillStyle,
                    background: attendancePeriod === key ? '#ff6b35' : '#fff',
                    color: attendancePeriod === key ? '#fff' : '#555',
                  }}>{label}</button>
              ))}
            </div>
            <div style={{ display: 'flex', alignItems: 'center', gap: 8, marginLeft: 'auto' }}>
              <button style={navBtnStyle} onClick={() => shiftPeriod(-1)}>‹</button>
              <button onClick={() => setAttendanceAnchor(new Date())}
                style={{ background: 'transparent', border: 'none', cursor: 'pointer', textAlign: 'center' }}>
                <div style={{ fontWeight: 800, fontSize: 14 }}>{rangeLabel(attendancePeriod, attendanceAnchor)}</div>
                <div style={{ fontSize: 10, color: '#888' }}>Tap for current {attendancePeriod}</div>
              </button>
              <button style={navBtnStyle} onClick={() => shiftPeriod(1)}>›</button>
            </div>
          </div>

          {attendanceLoading ? <Loading /> : attendance && (
            <>
              <div className={styles.summaryCards} style={{ margin: '0 24px 20px' }}>
                <Stat title="Students" value={attendanceTotals.students ?? attendanceStudents.length} />
                <Stat title="Present" value={attendanceTotals.present ?? 0} color="#2e7d32" />
                <Stat title="Absent" value={attendanceTotals.absent ?? 0} color="#c62828" />
                <Stat title="Late" value={attendanceTotals.late ?? 0} color="#b26a00" />
                <Stat title="Permission" value={attendanceTotals.permission ?? 0} color="#1565c0" />
                <Stat title="Unmarked" value={attendanceUnmarked} color="#999" />
                <Stat title="Attendance rate" value={`${attendanceRate.toFixed(0)}%`} color={rateColor(attendanceRate)} />
              </div>
              <div style={{ margin: '0 24px 14px', fontSize: 11, color: '#777' }}>
                Attendance rate = present ÷ (students × school days). This period has{' '}
                <strong>{attendanceTotals.schoolDays || 0} school days</strong>,{' '}
                <strong>{attendanceTotals.markedDays || attendanceDays.length} marked</strong>.
              </div>

              {ranking?.classes?.length > 0 && (
                <div className={styles.section} style={{ margin: '0 24px 20px' }}>
                  <h2>Class attendance ranking</h2>
                  <p style={{ margin: '0 0 10px', fontSize: 11, color: '#777' }}>
                    Highest present rate first. The arrow compares with the previous period
                    ({ranking.previousFrom} to {ranking.previousTo}).
                  </p>
                  <div className={styles.tableContainer}>
                    <table className={styles.table}>
                      <thead>
                        <tr><th>Rank</th><th>Class</th><th>Present</th><th>Absent</th><th>Rate</th><th>Previous</th><th>Move</th></tr>
                      </thead>
                      <tbody>
                        {ranking.classes.map((cls) => (
                          <tr key={cls.className}>
                            <td><strong>#{cls.rank}</strong></td>
                            <td><strong>{cls.className}</strong></td>
                            <td className={styles.success}>{cls.present}</td>
                            <td className={styles.danger}>{cls.absent}</td>
                            <td className={Number(cls.rate) >= 85 ? styles.success : Number(cls.rate) >= 70 ? styles.warning : styles.danger}>
                              <strong>{Number(cls.rate).toFixed(0)}%</strong>
                            </td>
                            <td>{cls.previousRank ? `#${cls.previousRank}` : 'New'}</td>
                            <td style={{ fontWeight: 800, color: cls.movement > 0 ? '#2e7d32' : cls.movement < 0 ? '#c62828' : '#888' }}>
                              {cls.movement > 0 ? `↑ ${cls.movement}` : cls.movement < 0 ? `↓ ${Math.abs(cls.movement)}` : '—'}
                            </td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                </div>
              )}

              {attendanceDays.length > 0 && (
                <div className={styles.section} style={{ margin: '0 24px 20px' }}>
                  <h2><FiBarChart2 /> Class trend</h2>
                  <div style={{ display: 'flex', gap: 3, alignItems: 'flex-end', overflowX: 'auto', padding: '8px 4px 0' }}>
                    {attendanceDays.map((day) => {
                      const p = day.present || 0, a = day.absent || 0, l = day.late || 0, e = day.permission || 0;
                      const h = (v) => `${Math.round((v / maxDay) * 140)}px`;
                      return (
                        <div key={day.date} style={{ minWidth: 34, textAlign: 'center' }}>
                          <div style={{ height: 145, width: 24, margin: '2px auto', background: '#f1f2f9', borderRadius: 6, display: 'flex', flexDirection: 'column', justifyContent: 'flex-end', overflow: 'hidden' }}>
                            {e > 0 && <div style={{ height: h(e), background: '#1565c0' }} />}
                            {l > 0 && <div style={{ height: h(l), background: '#e8872b' }} />}
                            {a > 0 && <div style={{ height: h(a), background: '#d32f2f' }} />}
                            {p > 0 && <div style={{ height: h(p), background: '#2e7d32' }} />}
                          </div>
                          <div style={{ fontSize: 8, fontWeight: 700 }}>{shortDate(day.date).split(' ')[0]}</div>
                          <div style={{ fontSize: 7, color: '#aaa' }}>{weekday(day.date)}</div>
                        </div>
                      );
                    })}
                  </div>
                  <div style={{ display: 'flex', gap: 14, marginTop: 10, fontSize: 10, color: '#666' }}>
                    <Legend color="#2e7d32" label="Present" />
                    <Legend color="#d32f2f" label="Absent" />
                    <Legend color="#e8872b" label="Late" />
                    <Legend color="#1565c0" label="Permission" />
                  </div>
                  <div style={{ marginTop: 12 }}>
                    <div style={{ display: 'grid', gridTemplateColumns: '1.5fr repeat(4, 40px)', gap: 4, fontSize: 10, fontWeight: 800, color: '#777', padding: '0 4px 4px' }}>
                      <span>Date</span><span>P</span><span>A</span><span>L</span><span>E</span>
                    </div>
                    {attendanceDays.map((day) => (
                      <div key={`row-${day.date}`} style={{ display: 'grid', gridTemplateColumns: '1.5fr repeat(4, 40px)', gap: 4, fontSize: 11, padding: '3px 4px', borderTop: '1px solid #f0f0f0' }}>
                        <span style={{ fontWeight: 700 }}>{fullDate(day.date)} · {weekday(day.date)}</span>
                        <span style={{ color: '#2e7d32', fontWeight: 800 }}>{day.present || 0}</span>
                        <span style={{ color: '#c62828', fontWeight: 800 }}>{day.absent || 0}</span>
                        <span style={{ color: '#b26a00', fontWeight: 800 }}>{day.late || 0}</span>
                        <span style={{ color: '#1565c0', fontWeight: 800 }}>{day.permission || 0}</span>
                      </div>
                    ))}
                  </div>
                </div>
              )}

              {attendanceStudents.some((s) => (s.flags || []).length) && (
                <div className={styles.section} style={{ margin: '0 24px 20px', borderLeft: '4px solid #d32f2f' }}>
                  <h2 style={{ color: '#c62828' }}>Follow-up needed</h2>
                  {(attendanceStudents || []).filter((s) => (s.flags || []).length).map((s) => (
                    <div key={s.schoolId || s.name} style={rowBetween}>
                      <strong>{s.name}</strong>
                      <span style={{ color: '#c62828', fontSize: 12, fontWeight: 700 }}>{(s.flags || []).join(' · ')}</span>
                    </div>
                  ))}
                </div>
              )}

              <div className={styles.section} style={{ margin: '0 24px 24px' }}>
                <h2><FiUsers /> Students ({attendanceVisible.length} of {attendanceStudents.length})</h2>
                <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8, alignItems: 'center', marginBottom: 12 }}>
                  {[['all', 'All'], ['absent', 'Absent'], ['present', 'Present'], ['late', 'Late'], ['permission', 'Permission']].map(([key, label]) => (
                    <button key={key} onClick={() => setAttendanceFilter(key)}
                      style={{
                        ...pillStyle,
                        padding: '7px 12px',
                        background: attendanceFilter === key ? '#ff6b35' : '#fff',
                        color: attendanceFilter === key ? '#fff' : '#555',
                      }}>
                      {label} ({attendanceCounts[key]})
                    </button>
                  ))}
                  <input
                    value={attendanceSearch}
                    onChange={(e) => setAttendanceSearch(e.target.value)}
                    placeholder="Search student by name…"
                    style={{
                      ...selectStyle, marginLeft: 'auto', minWidth: 220,
                      color: '#222', background: '#fff',
                    }}
                  />
                </div>
                <p style={{ margin: '0 0 10px', fontSize: 11, color: '#777' }}>
                  Rate = present ÷ school days in this period ({attendanceTotals.schoolDays || 0} days).
                </p>
                <div className={styles.tableContainer}>
                  <table className={styles.table}>
                    <thead>
                      <tr>
                        <th>#</th><th>Student</th><th>Present</th><th>Absent</th>
                        <th>Late</th><th>Permission</th><th>Days marked</th><th>Rate</th><th>Flags</th>
                      </tr>
                    </thead>
                    <tbody>
                      {attendanceVisible.map((s, index) => (
                        <Fragment key={s.schoolId || s.name || index}>
                          <tr style={{ cursor: 'pointer' }}
                            onClick={() => setOpenStudent(openStudent === (s.schoolId || s.name) ? null : (s.schoolId || s.name))}>
                            <td>{index + 1}</td>
                            <td><strong>{s.name}</strong></td>
                            <td className={styles.success}>{s.present}</td>
                            <td className={styles.danger}>{s.absent}</td>
                            <td className={styles.warning}>{s.late}</td>
                            <td>{s.permission}</td>
                            <td>{s.totalMarked}</td>
                            <td className={Number(s.attendanceRate) >= 85 ? styles.success : Number(s.attendanceRate) >= 70 ? styles.warning : styles.danger}>
                              <strong>{Number(s.attendanceRate || 0).toFixed(0)}%</strong>
                            </td>
                            <td style={{ fontSize: 11, color: '#c62828' }}>{(s.flags || []).length || ''}</td>
                          </tr>
                          {openStudent === (s.schoolId || s.name) && (
                            <tr key={`${s.schoolId || s.name}-detail`}>
                              <td colSpan={9} style={{ background: '#fafafa', padding: 14 }}>
                                <div style={{ fontWeight: 800, marginBottom: 8 }}>Exact marked dates</div>
                                <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8 }}>
                                  {(s.records || []).map((record) => (
                                    <span key={record.date} style={{
                                      padding: '5px 9px', borderRadius: 8, fontSize: 11, fontWeight: 700,
                                      background: record.status === 'present' ? '#e8f5e9' : record.status === 'absent' ? '#fdecec' : record.status === 'late' ? '#fff3e0' : '#e8f1fe',
                                      color: record.status === 'present' ? '#2e7d32' : record.status === 'absent' ? '#c62828' : record.status === 'late' ? '#b26a00' : '#1565c0',
                                    }}>
                                      {fullDate(record.date)} · {record.status.toUpperCase()}
                                    </span>
                                  ))}
                                </div>
                              </td>
                            </tr>
                          )}
                        </Fragment>
                      ))}
                    </tbody>
                  </table>
                </div>
              </div>
            </>
          )}
        </>
      )}

      {tab === 'marks' && (
        <>
          <div style={{ display: 'flex', flexWrap: 'wrap', gap: 12, margin: '0 24px 16px', alignItems: 'center' }}>
            <select value={markClass} onChange={(e) => { setMarkClass(e.target.value); setMarkReports([]); setMarkSubject(''); }} style={selectStyle}>
              {classes.map((c) => <option key={c} value={c}>{c}</option>)}
            </select>
            <select value={markTerm} onChange={(e) => setMarkTerm(e.target.value)} style={selectStyle}>
              {Array.from({ length: termCount }, (_, i) => i + 1).map((term) => (
                <option key={term} value={String(term)}>Term {term}</option>
              ))}
            </select>
            <div style={{ display: 'flex', gap: 6 }}>
              {[['list', 'By Mark List'], ['component', 'By Component']].map(([key, label]) => (
                <button key={key} onClick={() => setMarkMode(key)}
                  style={{
                    ...pillStyle,
                    background: markMode === key ? '#ff6b35' : '#fff',
                    color: markMode === key ? '#fff' : '#555',
                  }}>{label}</button>
              ))}
            </div>
          </div>

          {marksLoading ? <Loading /> : markReports.length === 0 ? (
            <div className={styles.section} style={{ margin: '0 24px' }}>
              <p style={{ color: '#777' }}>No mark lists for this class and term yet.</p>
            </div>
          ) : markMode === 'list' ? (
            <div className={styles.section} style={{ margin: '0 24px 24px' }}>
              <h2>All mark lists for {markClass}</h2>
              <p style={{ margin: '0 0 12px', fontSize: 11, color: '#777' }}>
                Tap a mark list to see each component. Only entered scores are counted.
              </p>
              <div className={styles.tableContainer}>
                <table className={styles.table}>
                  <thead>
                    <tr><th>Mark list</th><th>Average</th><th>Pass rate</th><th>Complete</th><th>Incomplete</th><th>Weak components</th></tr>
                  </thead>
                  <tbody>
                    {markReports.map((report) => (
                      <tr key={report.subjectName} style={{ cursor: report.exists ? 'pointer' : 'default' }}
                        onClick={() => {
                          if (!report.exists) return;
                          setMarkSubject(report.subjectName);
                          setMarkMode('component');
                        }}>
                        <td><strong>{report.subjectName}</strong>{!report.exists && <span style={{ color: '#999', fontSize: 10 }}> (no mark list)</span>}</td>
                        <td>{report.exists ? Number(report.stats?.average || 0).toFixed(1) : '-'}</td>
                        <td className={report.exists && Number(report.stats?.passRate) >= 50 ? styles.success : styles.danger}>
                          {report.exists ? `${Number(report.stats?.passRate || 0).toFixed(0)}%` : '-'}
                        </td>
                        <td>{report.exists ? report.stats?.complete ?? 0 : '-'}</td>
                        <td className={report.exists && Number(report.stats?.partial) > 0 ? styles.warning : ''}>
                          {report.exists ? report.stats?.partial ?? 0 : '-'}
                        </td>
                        <td style={{ fontSize: 11, color: '#c62828' }}>
                          {report.exists ? (report.stats?.lowComponents || []).join(', ') : '-'}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </div>
          ) : !markReport?.exists ? (
            <div className={styles.section} style={{ margin: '0 24px' }}>
              <p style={{ color: '#777' }}>This subject has no mark list for the selected term.</p>
            </div>
          ) : (
            <>
              <div style={{ display: 'flex', gap: 10, alignItems: 'center', margin: '0 24px 14px' }}>
                <select value={markSubject} onChange={(e) => setMarkSubject(e.target.value)} style={selectStyle}>
                  {markReports.filter((r) => r.exists).map((r) => (
                    <option key={r.subjectName} value={r.subjectName}>{r.subjectName}</option>
                  ))}
                </select>
                <span style={{ fontSize: 11, color: '#777' }}>{markClass} · Term {markTerm}</span>
              </div>

              <div className={styles.summaryCards} style={{ margin: '0 24px 20px' }}>
                <Stat title="Average" value={(markStats.complete ?? 0) > 0 ? markStats.average ?? 0 : '-'} />
                <Stat title="Pass rate" value={(markStats.complete ?? 0) > 0 ? `${Number(markStats.passRate || 0).toFixed(0)}%` : '-'}
                  color={rateColor(Number(markStats.passRate || 0))} />
                <Stat title="Highest" value={(markStats.complete ?? 0) > 0 ? markStats.highest ?? 0 : '-'} color="#2e7d32" />
                <Stat title="Lowest" value={(markStats.complete ?? 0) > 0 ? markStats.lowest ?? 0 : '-'} color="#c62828" />
                <Stat title="Complete" value={markStats.complete ?? 0} color="#2e7d32" />
                <Stat title="Incomplete" value={markStats.partial ?? 0} color="#b26a00" />
              </div>

              {(markStats.complete ?? 0) === 0 && (
                <div style={{ margin: '0 24px 14px', padding: '10px 14px', borderRadius: 10, background: '#fff8e6', color: '#8a5a00', fontSize: 12, fontWeight: 600 }}>
                  No student has all components filled yet. Incomplete students are not graded as Poor.
                </div>
              )}

              <div className={styles.section} style={{ margin: '0 24px 20px' }}>
                <h2>Component performance</h2>
                <p style={{ margin: '0 0 12px', fontSize: 11, color: '#777' }}>
                  Average of entered scores only. Blank cells are not treated as zero.
                </p>
                {components.map((component) => {
                  const entered = Number(component.markedCount || 0);
                  const low = component.low === true && entered > 0;
                  return (
                    <div key={component.name} style={{ marginBottom: 14 }}>
                      <div style={rowBetween}>
                        <div>
                          <strong>{String(component.name).replace(/_/g, ' ')}</strong>
                          {low && <span style={lowBadge}>LOW</span>}
                        </div>
                        <div style={{ fontWeight: 900, color: entered > 0 ? rateColor(component.rate) : '#999' }}>
                          {entered > 0 ? `${Number(component.average).toFixed(2)} out of ${Number(component.max).toFixed(0)}` : 'No scores'}
                        </div>
                      </div>
                      <div style={barTrack}>
                        <div style={{ ...barFill, width: `${entered > 0 ? Math.min(100, component.rate) : 0}%`, background: rateColor(component.rate) }} />
                      </div>
                      <div style={{ ...rowBetween, fontSize: 10, color: '#777', marginTop: 3 }}>
                        <span>{entered > 0 ? `${Number(component.rate || 0).toFixed(1)}% of maximum · ${entered} entered` : 'No student entered this component'}</span>
                        {entered > 0 && <span>Highest {component.highest} · Lowest {component.lowest}</span>}
                      </div>
                    </div>
                  );
                })}
              </div>

              <div className={styles.section} style={{ margin: '0 24px 24px' }}>
                <h2><FiUsers /> Students (lowest first)</h2>
                <div className={styles.tableContainer}>
                  <table className={styles.table}>
                    <thead>
                      <tr><th>Student</th><th>Total / 100</th><th>Grade</th><th>Status</th><th>Details</th></tr>
                    </thead>
                    <tbody>
                      {markStudents.map((student) => (
                        <Fragment key={student.studentName}>
                          <tr style={{ cursor: 'pointer' }}
                            onClick={() => setOpenMarkStudent(openMarkStudent === student.studentName ? null : student.studentName)}>
                            <td><strong>{student.studentName}</strong></td>
                            <td><strong>{student.marked ? Number(student.total).toFixed(1) : '-'}</strong></td>
                            <td>{student.complete ? student.grade : student.marked ? 'Incomplete' : '-'}</td>
                            <td className={student.complete ? (student.passStatus === 'Pass' ? styles.success : styles.danger) : styles.warning}>
                              {student.marked ? (student.complete ? student.passStatus : `${student.componentsEntered}/${student.componentsRequired} filled`) : 'Unmarked'}
                            </td>
                            <td style={{ fontSize: 11, color: '#c62828' }}>
                              {(student.lowComponents || []).join(', ')}
                            </td>
                          </tr>
                          {openMarkStudent === student.studentName && (
                            <tr key={`${student.studentName}-components`}>
                              <td colSpan={5} style={{ background: '#fafafa', padding: 14 }}>
                                <div style={{ display: 'flex', flexWrap: 'wrap', gap: 10 }}>
                                  {(student.scores || []).map((score) => (
                                    <div key={score.name} style={{
                                      padding: '8px 10px', borderRadius: 8, background: '#fff',
                                      border: `1px solid ${score.low && student.complete ? '#f3b4b4' : '#e6e8f0'}`, minWidth: 140,
                                    }}>
                                      <div style={{ fontSize: 11, color: '#666' }}>{String(score.name).replace(/_/g, ' ')}</div>
                                      <div style={{ fontWeight: 900, color: score.low && student.complete ? '#c62828' : '#222' }}>
                                        {Number(score.value).toFixed(1)} / {Number(score.max).toFixed(0)}
                                        {score.low && student.complete && <span style={{ ...lowBadge, marginLeft: 6 }}>LOW</span>}
                                      </div>
                                    </div>
                                  ))}
                                </div>
                              </td>
                            </tr>
                          )}
                        </Fragment>
                      ))}
                    </tbody>
                  </table>
                </div>
              </div>
            </>
          )}
        </>
      )}

      {tab === 'homework' && (
        <>
          <div style={{ display: 'flex', flexWrap: 'wrap', gap: 12, margin: '0 24px 16px', alignItems: 'center' }}>
            <select value={homeworkClass} onChange={(e) => setHomeworkClass(e.target.value)} style={selectStyle}>
              <option value="">All classes</option>
              {classes.map((c) => <option key={c} value={c}>{c}</option>)}
            </select>
            <input type="date" value={homeworkFrom} onChange={(e) => setHomeworkFrom(e.target.value)} style={selectStyle} />
            <span style={{ color: '#888' }}>to</span>
            <input type="date" value={homeworkTo} onChange={(e) => setHomeworkTo(e.target.value)} style={selectStyle} />
            <button onClick={loadHomework} style={{ ...pillStyle, background: '#ff6b35', color: '#fff' }}>
              Apply
            </button>
          </div>

          {homeworkLoading ? <Loading /> : homework.length === 0 ? (
            <div className={styles.section} style={{ margin: '0 24px' }}>
              <p style={{ color: '#777' }}>No homework found for these filters.</p>
            </div>
          ) : (
            <div className={styles.section} style={{ margin: '0 24px 24px' }}>
              <h2><FiBookOpen /> Homework ({homework.length})</h2>
              <div className={styles.tableContainer}>
                <table className={styles.table}>
                  <thead>
                    <tr>
                      <th>Date</th><th>Title</th><th>Class</th><th>Subject</th><th>Teacher</th>
                      <th>Max</th><th>Scored</th><th>Average</th><th>Zero</th><th>Low</th>
                    </tr>
                  </thead>
                  <tbody>
                    {homework.map((item) => (
                      <Fragment key={item.id}>
                        <tr style={{ cursor: 'pointer' }} onClick={() => openHomeworkDetail(item)}>
                          <td>{fullDate(item.homework_date)}</td>
                          <td><strong>{item.title}</strong></td>
                          <td>{item.class_name}</td>
                          <td>{item.subject_name}</td>
                          <td>{item.teacher_name || '-'}</td>
                          <td>{Number(item.max_score).toFixed(0)}</td>
                          <td>{item.score_count}</td>
                          <td><strong>{Number(item.average_score || 0).toFixed(1)}</strong></td>
                          <td className={Number(item.zero_count) > 0 ? styles.danger : ''}>{item.zero_count}</td>
                          <td className={Number(item.low_count) > 0 ? styles.warning : ''}>{item.low_count}</td>
                        </tr>
                        {openHomework === item.id && (
                          <tr key={`${item.id}-detail`}>
                            <td colSpan={10} style={{ background: '#fafafa', padding: 14 }}>
                              {homeworkDetail == null ? <span style={{ color: '#777' }}>Loading scores…</span> : (
                                <div>
                                  <div style={{ fontWeight: 800, marginBottom: 8 }}>
                                    Scores for {homeworkDetail.title}
                                  </div>
                                  {homeworkDetail.image_data && (
                                    <img
                                      src={imageDataUri(homeworkDetail.image_data)}
                                      alt="Homework"
                                      style={{ maxWidth: '100%', maxHeight: 260, borderRadius: 10, marginBottom: 10, border: '1px solid #e6e8f0' }}
                                    />
                                  )}
                                  {homeworkDetail.scores?.length ? (
                                    <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8 }}>
                                      {homeworkDetail.scores.map((score) => (
                                        <div key={score.id} style={{
                                          padding: '7px 10px', borderRadius: 8, background: '#fff',
                                          border: '1px solid #e6e8f0', fontSize: 12,
                                        }}>
                                          <div style={{ fontWeight: 700 }}>{score.student_name}</div>
                                          <div>
                                            <strong>{Number(score.score).toFixed(Number(score.score) % 1 ? 1 : 0)} / {Number(homeworkDetail.max_score).toFixed(0)}</strong>
                                            {' '}
                                            <span style={{
                                              color: score.grade === 'Call parent' ? '#b00020' : score.grade === 'Poor' ? '#c62828' : score.grade === 'Not Bad' ? '#b26a00' : '#2e7d32',
                                              fontWeight: 700, fontSize: 11,
                                            }}>{score.grade}</span>
                                          </div>
                                          <div style={{ fontSize: 9, color: '#999' }}>{fullDate(score.score_date)}</div>
                                        </div>
                                      ))}
                                    </div>
                                  ) : (
                                    <span style={{ color: '#777' }}>No scores entered yet.</span>
                                  )}
                                </div>
                              )}
                            </td>
                          </tr>
                        )}
                      </Fragment>
                    ))}
                  </tbody>
                </table>
              </div>
            </div>
          )}
        </>
      )}
    </div>
  );
};

const selectStyle = {
  padding: '10px 12px', borderRadius: 8, border: '1px solid #d7dae5',
  background: '#fff', fontSize: 13, fontWeight: 600, color: '#333',
};
const pillStyle = {
  padding: '9px 16px', borderRadius: 20, border: '1px solid #e0e0e0',
  fontSize: 12, fontWeight: 700, cursor: 'pointer',
};
const navBtnStyle = {
  width: 30, height: 30, borderRadius: 15, border: '1px solid #e0e0e0',
  background: '#fff', cursor: 'pointer', fontSize: 18, lineHeight: 1,
};
const rowBetween = {
  display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 12,
};
const barTrack = {
  height: 8, borderRadius: 5, background: '#eef0f6', marginTop: 6, overflow: 'hidden',
};
const barFill = { height: '100%', borderRadius: 5 };
const lowBadge = {
  display: 'inline-block', marginLeft: 8, padding: '2px 6px', borderRadius: 6,
  background: '#fdecec', color: '#c62828', fontSize: 9, fontWeight: 900,
};

const Stat = ({ title, value, color = '#222' }) => (
  <div className={styles.card}>
    <h3>{title}</h3>
    <div className={styles.bigNumber} style={{ color }}>{value}</div>
  </div>
);

const Legend = ({ color, label }) => (
  <span style={{ display: 'inline-flex', alignItems: 'center', gap: 5 }}>
    <span style={{ width: 10, height: 10, borderRadius: 3, background: color }} />
    {label}
  </span>
);

const Loading = () => (
  <div className={styles.loadingContainer}>
    <div className={styles.spinner} />
    <p>Loading report…</p>
  </div>
);

export default SmartReport;
