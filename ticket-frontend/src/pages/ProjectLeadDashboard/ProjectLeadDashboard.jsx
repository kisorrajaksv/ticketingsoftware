import React, { useState, useEffect, useMemo } from 'react';
import { useNavigate } from 'react-router-dom';
import axios from 'axios';
import { getRolePath } from '../../utils/roleRoutes';
import {
  FolderKanban,
  FileSpreadsheet,
  Ticket,
  Users,
  CheckCircle2,
  Clock,
  AlertCircle,
  AlertTriangle,
  RotateCcw,
  Search,
  Filter,
  Eye,
  Plus,
  ExternalLink,
  X,
  UserPlus,
  Trash2,
  History,
  ShieldCheck,
  Check,
  LogOut,
  Rocket
} from 'lucide-react';
import RoleSidebar from '../../components/RoleSidebar/RoleSidebar';
import TopNavbar from '../../components/TopNavbar/TopNavbar';
import CustomSelect from '../../components/CustomSelect/CustomSelect';
import TicketDetailModal from '../../components/TicketDetailModal/TicketDetailModal';
import { formatIndianDate } from '../../utils/dateFormat';
import { isTicketLockActive, getTicketLockRemainingLabel } from '../../utils/ticketLock';
import { useRealtimeSync } from '../../hooks/useRealtimeSync';
import SkeletonLoader from '../../components/SkeletonLoader/SkeletonLoader';
import '../../styles/admin.css';
import './ProjectLeadDashboard.css';

const PLD_STATUS_OPTIONS = [
  { value: 'All', label: 'All Statuses' },
  { value: 'Open', label: 'Open' },
  { value: 'In Progress', label: 'In Progress' },
  { value: 'Resolved', label: 'Resolved (Ready for QA)' },
  { value: 'Closed', label: 'Closed' },
  { value: 'Reopened', label: 'Reopened' }
];

const PLD_SEVERITY_OPTIONS = [
  { value: 'All', label: 'All Severities' },
  { value: 'Critical', label: 'Critical' },
  { value: 'High', label: 'High' },
  { value: 'Medium', label: 'Medium' },
  { value: 'Low', label: 'Low' }
];

export default function ProjectLeadDashboard() {
  const navigate = useNavigate();
  const [loading, setLoading] = useState(true);
  const [dashboardData, setDashboardData] = useState(null);
  const [tickets, setTickets] = useState([]);
  const [showLogoutModal, setShowLogoutModal] = useState(false);
  const [userName, setUserName] = useState(() => localStorage.getItem('userName') || '');
  const [userEmail, setUserEmail] = useState(() => localStorage.getItem('userEmail') || '');

  // Ticket Filters & Search
  const [searchQuery, setSearchQuery] = useState('');
  const [statusFilter, setStatusFilter] = useState('All');
  const [severityFilter, setSeverityFilter] = useState('All');
  const [projectFilter, setProjectFilter] = useState('All');

  // Selected Ticket for Detail / Preview Modal
  const [selectedTicketId, setSelectedTicketId] = useState(null);

  // Developer Assignment Modal
  const [devModalProject, setDevModalProject] = useState(null);
  const [availableDevelopers, setAvailableDevelopers] = useState([]);
  const [projectAssignedDevs, setProjectAssignedDevs] = useState([]);
  const [selectedDevIdsToAssign, setSelectedDevIdsToAssign] = useState([]);
  const [devAssignmentNotes, setDevAssignmentNotes] = useState('');
  const [assigningDevsLoading, setAssigningDevsLoading] = useState(false);
  const [devModalError, setDevModalError] = useState('');
  const [devModalSuccess, setDevModalSuccess] = useState('');
  const [devHistory, setDevHistory] = useState([]);
  const [showDevHistory, setShowDevHistory] = useState(false);

  // Ready for Deployment Request Modal
  const [deployModalProject, setDeployModalProject] = useState(null);
  const [deployPriority, setDeployPriority] = useState('High');
  const [deployNotes, setDeployNotes] = useState('The project is ready for Deployment.');
  const [deploySubmitting, setDeploySubmitting] = useState(false);
  const [deployError, setDeployError] = useState('');
  const [deploySuccess, setDeploySuccess] = useState('');

  useEffect(() => {
    const token = localStorage.getItem('token');
    if (!token) {
      navigate('/', { replace: true });
      return;
    }
    fetchDashboardStats();
    fetchTickets();
    fetchAvailableDevelopers();
  }, [navigate]);

  useRealtimeSync(['tickets', 'projects', 'users', 'dashboard', 'approvals'], () => {
    fetchDashboardStats();
    fetchTickets();
    fetchAvailableDevelopers();
  });

  const fetchDashboardStats = async () => {
    setLoading(true);
    try {
      const token = localStorage.getItem('token');
      const res = await axios.get('http://localhost:5000/api/project-lead/dashboard-stats', {
        headers: { Authorization: `Bearer ${token}` }
      });
      setDashboardData(res.data);
    } catch (err) {
      console.error('Error fetching project lead stats:', err);
    } finally {
      setLoading(false);
    }
  };

  const fetchTickets = async () => {
    try {
      const token = localStorage.getItem('token');
      const res = await axios.get('http://localhost:5000/api/admin/tickets', {
        headers: { Authorization: `Bearer ${token}` }
      });
      setTickets(res.data || []);
    } catch (err) {
      console.error('Error fetching tickets:', err);
    }
  };

  const fetchAvailableDevelopers = async () => {
    try {
      const token = localStorage.getItem('token');
      const res = await axios.get('http://localhost:5000/api/admin/developers', {
        headers: { Authorization: `Bearer ${token}` }
      });
      setAvailableDevelopers(res.data || []);
    } catch (err) {
      console.error('Error fetching developers:', err);
    }
  };

  const openDevModal = async (project) => {
    setDevModalProject(project);
    setDevModalError('');
    setDevModalSuccess('');
    setSelectedDevIdsToAssign([]);
    setDevAssignmentNotes('');
    setShowDevHistory(false);

    try {
      const token = localStorage.getItem('token');
      const [devsRes, histRes] = await Promise.all([
        axios.get(`http://localhost:5000/api/admin/projects/${project.id}/developers`, {
          headers: { Authorization: `Bearer ${token}` }
        }),
        axios.get(`http://localhost:5000/api/admin/projects/${project.id}/developer-history`, {
          headers: { Authorization: `Bearer ${token}` }
        })
      ]);
      setProjectAssignedDevs(devsRes.data || []);
      setDevHistory(histRes.data || []);
    } catch (err) {
      console.error('Error loading project developers:', err);
    }
  };

  const handleAssignDevsToProject = async (e) => {
    e.preventDefault();
    if (selectedDevIdsToAssign.length === 0) {
      setDevModalError('Please select at least one developer to assign.');
      return;
    }
    setAssigningDevsLoading(true);
    setDevModalError('');
    setDevModalSuccess('');

    try {
      const token = localStorage.getItem('token');
      const res = await axios.post(
        `http://localhost:5000/api/admin/projects/${devModalProject.id}/developers`,
        { developer_ids: selectedDevIdsToAssign, notes: devAssignmentNotes },
        { headers: { Authorization: `Bearer ${token}` } }
      );
      setDevModalSuccess(res.data.message || 'Developers assigned successfully.');
      setSelectedDevIdsToAssign([]);
      setDevAssignmentNotes('');

      // Refresh list
      const updated = await axios.get(`http://localhost:5000/api/admin/projects/${devModalProject.id}/developers`, {
        headers: { Authorization: `Bearer ${token}` }
      });
      setProjectAssignedDevs(updated.data || []);
      fetchDashboardStats();
    } catch (err) {
      setDevModalError(err.response?.data?.error || 'Failed to assign developers.');
    } finally {
      setAssigningDevsLoading(false);
    }
  };

  const handleRemoveDevFromProject = async (developerId) => {
    if (!window.confirm('Remove this developer from the project?')) return;
    try {
      const token = localStorage.getItem('token');
      await axios.delete(`http://localhost:5000/api/admin/projects/${devModalProject.id}/developers/${developerId}`, {
        headers: { Authorization: `Bearer ${token}` }
      });
      setProjectAssignedDevs((prev) => prev.filter((d) => d.developer_id !== developerId));
      fetchDashboardStats();
    } catch (err) {
      setDevModalError(err.response?.data?.error || 'Failed to remove developer.');
    }
  };

  const toggleSelectDev = (devId) => {
    setSelectedDevIdsToAssign((prev) =>
      prev.includes(devId) ? prev.filter((id) => id !== devId) : [...prev, devId]
    );
  };

  const confirmLogout = () => {
    localStorage.clear();
    navigate('/', { replace: true });
  };

  const displayName = userName || (userEmail ? userEmail.split('@')[0] : 'Project Lead');

  const summary = dashboardData?.summary || {
    totalAssignedProjects: 0,
    totalTestCases: 0,
    passedTestCases: 0,
    failedTestCases: 0,
    blockedTestCases: 0,
    totalSheets: 0,
    totalBugTickets: 0,
    openTickets: 0,
    inProgressTickets: 0,
    resolvedTickets: 0,
    closedTickets: 0,
    reopenedTickets: 0
  };

  const projects = dashboardData?.projects || [];

  // Filtered Tickets
  const filteredTickets = useMemo(() => {
    return tickets.filter((t) => {
      const q = searchQuery.toLowerCase().trim();
      const matchesSearch =
        !q ||
        t.ticket_code?.toLowerCase().includes(q) ||
        t.title?.toLowerCase().includes(q) ||
        t.test_case_id?.toLowerCase().includes(q) ||
        t.module?.toLowerCase().includes(q);

      const matchesStatus = statusFilter === 'All' || t.status === statusFilter;
      const matchesSeverity = severityFilter === 'All' || t.severity === severityFilter;
      const matchesProj = projectFilter === 'All' || String(t.project_id) === projectFilter;

      return matchesSearch && matchesStatus && matchesSeverity && matchesProj;
    });
  }, [tickets, searchQuery, statusFilter, severityFilter, projectFilter]);

  const openDeployModal = (proj) => {
    setDeployModalProject(proj);
    setDeployPriority('High');
    setDeployNotes('The project is ready for Deployment.');
    setDeployError('');
    setDeploySuccess('');
  };

  const handleSubmitDeployRequest = async (e) => {
    e.preventDefault();
    if (!deployModalProject) return;
    setDeploySubmitting(true);
    setDeployError('');
    setDeploySuccess('');
    try {
      const token = localStorage.getItem('token');
      const { data } = await axios.post(
        `http://localhost:5000/api/admin/projects/${deployModalProject.id}/deployment-request`,
        {
          priority: deployPriority,
          details: deployNotes
        },
        { headers: { Authorization: `Bearer ${token}` } }
      );
      setDeploySuccess(
        `Request ${data?.approval?.req_code || ''} sent to QA Lead! Waiting for QA Lead approval.`
      );
      window.dispatchEvent(new CustomEvent('workspace-approvals-updated'));
      await fetchDashboardStats();
    } catch (err) {
      setDeployError(err.response?.data?.error || 'Failed to send deployment request.');
    } finally {
      setDeploySubmitting(false);
    }
  };

  const pldProjectOptions = useMemo(() => {
    return [
      { value: 'All', label: 'All Projects' },
      ...projects.map((p) => ({ value: String(p.id), label: p.name }))
    ];
  }, [projects]);

  return (
    <div className="admin-layout">
      {/* Sign Out Modal */}
      {showLogoutModal && (
        <div id="pld-logout-modal-overlay" className="modal-overlay" onMouseDown={(e) => e.target === e.currentTarget && setShowLogoutModal(false)}>
          <section id="pld-logout-modal" className="modal-content" role="dialog" aria-modal="true">
            <div className="modal-icon"><LogOut size={21} /></div>
            <h2 id="pld-logout-modal-title" className="modal-title">Sign out of your workspace?</h2>
            <p className="modal-text">You can sign back in at any time with your project lead account.</p>
            <div className="modal-actions">
              <button id="pld-logout-cancel-btn" className="modal-btn modal-btn-cancel" onClick={() => setShowLogoutModal(false)}>
                Stay signed in
              </button>
              <button id="pld-logout-confirm-btn" className="modal-btn modal-btn-confirm" onClick={confirmLogout}>
                Sign out
              </button>
            </div>
          </section>
        </div>
      )}

      {/* Role Sidebar */}
      <RoleSidebar
        roleName="Project Lead"
        homeRoute="/project-lead"
        onLogout={() => setShowLogoutModal(true)}
      />

      <main id="pld-main-content" className="main-content">
        <TopNavbar pageTitle="Project Lead Console" />
        {/* Dashboard Container */}
        <div className="pld-container">
          {/* Welcome Banner */}
          <section id="pld-welcome-banner" className="pld-welcome-banner">
            <div className="pld-welcome-content">
              <div className="pld-eyebrow">
                <FolderKanban size={13} /> Project Lead Workspace Console
              </div>
              <h1 id="pld-welcome-heading">Welcome, Project Lead {displayName}!</h1>
              <p>
                Direct roadmap execution, assign engineering developers to your projects, inspect complete test case sheets, and triage bug tickets through to closure.
              </p>
              <div className="pld-welcome-meta">
                <span className="pld-meta-pill live">
                  <span className="pld-live-dot" /> Online
                </span>
                <span className="pld-meta-pill">Assigned Projects: {summary.totalAssignedProjects}</span>
                <span className="pld-meta-pill">Active Tickets: {summary.openTickets + summary.inProgressTickets + summary.reopenedTickets}</span>
              </div>
            </div>
          </section>

          {/* Metric Summary Cards Grid (Section 3) */}
          <div className="pld-metrics-grid">
            <div className="pld-metric-card primary">
              <div className="pld-mc-top">
                <span className="pld-mc-label">Assigned Projects</span>
                <div className="pld-mc-icon"><FolderKanban size={18} color="#2563EB" /></div>
              </div>
              <div className="pld-mc-val">{summary.totalAssignedProjects}</div>
              <div className="pld-mc-sub">{summary.totalSheets} Test Case Sheets</div>
            </div>

            <div className="pld-metric-card">
              <div className="pld-mc-top">
                <span className="pld-mc-label">Total Test Cases</span>
                <div className="pld-mc-icon"><FileSpreadsheet size={18} color="#2563EB" /></div>
              </div>
              <div className="pld-mc-val">{summary.totalTestCases}</div>
              <div className="pld-mc-sub green">{summary.passedTestCases} Passed ({summary.totalTestCases ? Math.round((summary.passedTestCases / summary.totalTestCases) * 100) : 0}%)</div>
            </div>

            <div className="pld-metric-card danger">
              <div className="pld-mc-top">
                <span className="pld-mc-label">Failed Test Cases</span>
                <div className="pld-mc-icon"><AlertCircle size={18} color="#DC2626" /></div>
              </div>
              <div className="pld-mc-val">{summary.failedTestCases}</div>
              <div className="pld-mc-sub red">{summary.blockedTestCases} Blocked Cases</div>
            </div>

            <div className="pld-metric-card warning">
              <div className="pld-mc-top">
                <span className="pld-mc-label">Total Bug Tickets</span>
                <div className="pld-mc-icon"><Ticket size={18} color="#D97706" /></div>
              </div>
              <div className="pld-mc-val">{summary.totalBugTickets}</div>
              <div className="pld-mc-sub amber">{summary.openTickets} Open &bull; {summary.inProgressTickets} In Progress</div>
            </div>

            <div className="pld-metric-card success">
              <div className="pld-mc-top">
                <span className="pld-mc-label">Resolved (Ready for QA)</span>
                <div className="pld-mc-icon"><CheckCircle2 size={18} color="#16A34A" /></div>
              </div>
              <div className="pld-mc-val">{summary.resolvedTickets}</div>
              <div className="pld-mc-sub green">{summary.closedTickets} Verified & Closed</div>
            </div>
          </div>

          {/* Section A: Assigned Projects Overview */}
          <section id="pld-projects-section" className="pld-section">
            <div className="pld-section-header">
              <div>
                <h2 id="pld-projects-heading">Assigned Projects Overview</h2>
                <p>Projects allocated under your leadership. Click to access complete test case sheets or manage developers.</p>
              </div>
            </div>

            {projects.length === 0 ? (
              <div className="pld-empty-card">
                <FolderKanban size={36} color="#94A3B8" />
                <h3 id="pld-empty-projects-heading">No Projects Assigned Yet</h3>
                <p>When an administrator or QA Manager assigns you as Project Lead on a project, it will appear here.</p>
              </div>
            ) : (
              <div className="pld-projects-table-wrap">
                <table id="pld-projects-table" className="pld-table">
                  <thead>
                    <tr>
                      <th>Project Code & Name</th>
                      <th>Status & Priority</th>
                      <th>Progress</th>
                      <th>Developers</th>
                      <th>Test Cases</th>
                      <th>Bug Tickets</th>
                      <th style={{ textAlign: 'right' }}>Actions</th>
                    </tr>
                  </thead>
                  <tbody>
                    {projects.map((proj) => (
                      <tr
                        key={proj.id}
                        style={{ cursor: 'pointer' }}
                        onClick={(e) => {
                          if (!e.target.closest('button, a')) {
                            navigate(getRolePath(`/projects/${proj.id}`), { state: { project: proj } });
                          }
                        }}
                      >
                        <td>
                          <div className="pld-proj-col">
                            <strong>{proj.name}</strong>
                            <span>{proj.project_code}</span>
                          </div>
                        </td>
                        <td>
                          <div className="pld-status-cell">
                            <span className={`pld-badge ${(proj.status || '').toLowerCase().replace(/\s+/g, '-')}`}>
                              {proj.status || 'Active'}
                            </span>
                            <span className="pld-sub-text">{proj.priority || 'Medium'} Priority</span>
                          </div>
                        </td>
                        <td>
                          <div className="pld-progress-col">
                            <div className="pld-progress-bar-bg">
                              <div
                                className="pld-progress-bar-fill"
                                style={{ width: `${proj.progress || 0}%` }}
                              />
                            </div>
                            <span>{proj.progress || 0}%</span>
                          </div>
                        </td>
                        <td>
                          <div className="pld-devs-count-chip">
                            <Users size={13} />
                            <span>{proj.assigned_devs_count || 0} Devs</span>
                          </div>
                        </td>
                        <td>
                          <div className="pld-tc-stat">
                            <span>{proj.sheets_count || 0} Sheets</span>
                          </div>
                        </td>
                        <td>
                          <div className="pld-tickets-stat">
                            <strong>{proj.tickets_count || 0} Total</strong>
                            <small className="red">{proj.open_tickets || 0} Open</small>
                          </div>
                        </td>
                        <td style={{ textAlign: 'right' }}>
                          <div className="pld-actions-group">
                            <button
                              id={`pld-proj-sheet-btn-${proj.id}`}
                              type="button"
                              className="pld-btn-action sheet"
                              onClick={() => navigate(getRolePath(`/projects/${proj.id}/sheet`), { state: { project: proj } })}
                              title="Open complete Google Sheets-style test execution matrix"
                            >
                              <FileSpreadsheet size={13} />
                              <span>Test Sheet</span>
                            </button>
                            <button
                              id={`pld-proj-devs-btn-${proj.id}`}
                              type="button"
                              className="pld-btn-action devs"
                              onClick={() => openDevModal(proj)}
                              title="Assign or remove developers for this project"
                            >
                              <UserPlus size={13} />
                              <span>Developers</span>
                            </button>
                            <button
                              id={`pld-proj-deploy-btn-${proj.id}`}
                              type="button"
                              className={`pld-btn-action deploy ${proj.latest_deployment_request_status === 'Pending'
                                  ? 'pending'
                                  : proj.latest_deployment_request_status === 'Approved'
                                    ? 'approved'
                                    : ''
                                }`}
                              onClick={() => openDeployModal(proj)}
                              title="Notify QA Lead that this project is ready for Deployment"
                            >
                              <Rocket size={13} />
                              <span>
                                {proj.latest_deployment_request_status === 'Pending'
                                  ? 'Deploy Pending'
                                  : proj.latest_deployment_request_status === 'Approved'
                                    ? 'Deploy Approved'
                                    : 'Ready for Deploy'}
                              </span>
                            </button>
                            <button
                              id={`pld-proj-details-btn-${proj.id}`}
                              type="button"
                              className="pld-btn-action details"
                              onClick={() => navigate(getRolePath(`/projects/${proj.id}`), { state: { project: proj } })}
                              title="Open Project Workspace Details"
                            >
                              <ExternalLink size={13} />
                            </button>
                          </div>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </section>

          {/* Section B: Project Bug Tickets & Developer Assignment */}
          <section id="pld-tickets-section" className="pld-section">
            <div className="pld-section-header">
              <div>
                <h2 id="pld-tickets-heading">Project Bug Tickets Management</h2>
                <p>Monitor defects raised from failed test cases, assign project developers, review resolution evidence, and track fixes.</p>
              </div>
              <div className="pld-ticket-count-pill">{filteredTickets.length} Tickets</div>
            </div>

            {/* Filter Bar */}
            <div className="pld-filters-bar">
              <div className="pld-search-box">
                <Search size={15} />
                <input
                  id="pld-search-input"
                  type="text"
                  autoComplete="off"
                  maxLength={100}
                  placeholder="Search by ticket ID, title, module..."
                  value={searchQuery}
                  onChange={(e) => setSearchQuery(e.target.value)}
                />
              </div>

              <div className="pld-filter-selects" style={{ display: 'flex', gap: '8px', flexWrap: 'wrap' }}>
                <CustomSelect
                  id="pld-status-filter"
                  value={statusFilter}
                  onChange={setStatusFilter}
                  options={PLD_STATUS_OPTIONS}
                  variant="filter"
                  placeholder="All Statuses"
                />

                <CustomSelect
                  id="pld-severity-filter"
                  value={severityFilter}
                  onChange={setSeverityFilter}
                  options={PLD_SEVERITY_OPTIONS}
                  variant="filter"
                  placeholder="All Severities"
                />

                {projects.length > 1 && (
                  <CustomSelect
                    id="pld-project-filter"
                    value={projectFilter}
                    onChange={setProjectFilter}
                    options={pldProjectOptions}
                    variant="filter"
                    placeholder="All Projects"
                  />
                )}
              </div>
            </div>

            {/* Tickets Table */}
            {loading && tickets.length === 0 ? (
              <SkeletonLoader variant="table" rows={5} />
            ) : filteredTickets.length === 0 ? (
              <div className="pld-empty-card">
                <Ticket size={34} color="#94A3B8" />
                <h3 id="pld-empty-tickets-heading">No Bug Tickets Found</h3>
                <p>No tickets match the selected filters or search query.</p>
              </div>
            ) : (
              <div className="pld-projects-table-wrap">
                <table id="pld-tickets-table" className="pld-table">
                  <thead>
                    <tr>
                      <th>Ticket ID</th>
                      <th>Project</th>
                      <th>Defect Title & Module</th>
                      <th>Test Case ID</th>
                      <th>Severity</th>
                      <th>Status</th>
                      <th>Assigned Developer</th>
                      <th style={{ textAlign: 'right' }}>Actions</th>
                    </tr>
                  </thead>
                  <tbody>
                    {filteredTickets.map((ticket) => (
                      <tr key={ticket.id}>
                        <td>
                          <span className="pld-ticket-code-tag">{ticket.ticket_code}</span>
                        </td>
                        <td>
                          <span className="pld-ticket-proj">{ticket.project_name || ticket.project_code}</span>
                        </td>
                        <td>
                          <div className="pld-ticket-title-col">
                            <strong>{ticket.title}</strong>
                            <span>{ticket.module || 'General'} {ticket.sub_module ? `· ${ticket.sub_module}` : ''}</span>
                          </div>
                        </td>
                        <td>
                          <span className="pld-tc-pill">{ticket.test_case_id || 'TC-GEN'}</span>
                        </td>
                        <td>
                          <span className={`pld-sev-badge ${(ticket.severity || 'medium').toLowerCase()}`}>
                            {ticket.severity || 'Medium'}
                          </span>
                        </td>
                        <td>
                          <div style={{ display: 'flex', flexDirection: 'column', gap: '4px' }}>
                            <span className={`pld-status-badge ${(ticket.status || '').toLowerCase().replace(/\s+/g, '-')}`}>
                              {ticket.status}
                            </span>
                            {isTicketLockActive(ticket) && ticket.locked_by && (
                              <span style={{ fontSize: '10.5px', fontWeight: 600, color: '#B45309' }}>
                                Locked: {ticket.locked_by} ({getTicketLockRemainingLabel(ticket)})
                              </span>
                            )}
                          </div>
                        </td>
                        <td>
                          <span className="pld-dev-name-pill">
                            {ticket.assigned_to && ticket.assigned_to !== 'Unassigned'
                              ? ticket.assigned_to
                              : '— Unassigned'}
                          </span>
                        </td>
                        <td style={{ textAlign: 'right' }}>
                          <button
                            id={`pld-ticket-preview-btn-${ticket.id}`}
                            type="button"
                            className="pld-btn-preview-ticket"
                            onClick={() => setSelectedTicketId(ticket.id)}
                            title="Open ticket to resolve directly, assign a developer, or inspect resolution"
                          >
                            <Eye size={13} />
                            <span>
                              {['Open', 'In Progress', 'Reopened'].includes(ticket.status) ? 'View / Resolve' : 'View Report'}
                            </span>
                          </button>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </section>
        </div>
      </main>

      {/* Developer Assignment to Project Modal (Section 4) */}
      {devModalProject && (
        <div id="pld-dev-modal-overlay" className="modal-overlay" onMouseDown={(e) => e.target === e.currentTarget && setDevModalProject(null)}>
          <div id="pld-dev-modal-card" className="pld-dev-modal-card">
            <div className="pld-modal-header">
              <div>
                <span className="pld-modal-badge"><Users size={14} /> DEVELOPER MANAGEMENT</span>
                <h3 id="pld-dev-modal-title">Assign Developers: {devModalProject.name}</h3>
                <p className="pld-modal-sub">
                  Project Code: <strong>{devModalProject.project_code}</strong> &bull; Assigned Project Lead: <strong>{displayName}</strong>
                </p>
              </div>
              <button
                id="pld-dev-modal-close-btn"
                type="button"
                className="rbt-close-btn"
                onClick={() => setDevModalProject(null)}
              >
                <X size={18} />
              </button>
            </div>

            <div className="pld-modal-body">
              {devModalError && (
                <div className="rbt-error-alert" style={{ marginBottom: 12 }}>
                  <AlertCircle size={15} />
                  <span>{devModalError}</span>
                </div>
              )}
              {devModalSuccess && (
                <div className="tdm-alert-box success" style={{ marginBottom: 12 }}>
                  <CheckCircle2 size={15} />
                  <span>{devModalSuccess}</span>
                </div>
              )}

              {/* Top: Currently Assigned Developers */}
              <div className="pld-dev-section">
                <div className="pld-dev-section-title">
                  <span>Currently Assigned Engineering Developers ({projectAssignedDevs.length})</span>
                </div>

                {projectAssignedDevs.length === 0 ? (
                  <p className="pld-empty-hint">No developers assigned to this project yet. Select developers below.</p>
                ) : (
                  <div className="pld-assigned-devs-list">
                    {projectAssignedDevs.map((d) => (
                      <div key={d.developer_id} className="pld-dev-item-card">
                        <div className="pld-dev-avatar">
                          {d.developer_name ? d.developer_name.charAt(0).toUpperCase() : 'D'}
                        </div>
                        <div className="pld-dev-info">
                          <strong>{d.developer_name}</strong>
                          <span>{d.emp_id || 'EMP'} &bull; {d.developer_email}</span>
                          <small>Assigned on {formatIndianDate(d.assigned_at)}</small>
                        </div>
                        <button
                          id={`pld-remove-dev-btn-${d.developer_id}`}
                          type="button"
                          className="pld-btn-remove-dev"
                          onClick={() => handleRemoveDevFromProject(d.developer_id)}
                          title="Remove from project"
                        >
                          <Trash2 size={13} />
                          <span>Remove</span>
                        </button>
                      </div>
                    ))}
                  </div>
                )}
              </div>

              {/* Bottom: Assign New Developers Form */}
              <form id="pld-assign-devs-form" onSubmit={handleAssignDevsToProject} className="pld-assign-form">
                <div className="pld-dev-section-title">Available Team Members (Developers & QA)</div>
                <div className="pld-avail-devs-grid">
                  {availableDevelopers.map((dev) => {
                    const isAlreadyAssigned = projectAssignedDevs.some((d) => d.developer_id === dev.id);
                    const isSelected = selectedDevIdsToAssign.includes(dev.id);

                    return (
                      <div
                        id={`pld-avail-dev-card-${dev.id}`}
                        key={dev.id}
                        className={`pld-avail-dev-card ${isSelected ? 'selected' : ''} ${isAlreadyAssigned ? 'assigned' : ''}`}
                        onClick={() => !isAlreadyAssigned && toggleSelectDev(dev.id)}
                      >
                        <div className="pld-avail-check">
                          {isSelected ? <Check size={14} color="#fff" /> : null}
                        </div>
                        <div className="pld-avail-info">
                          <strong style={{ display: 'flex', alignItems: 'center', gap: '6px' }}>
                            {dev.full_name}
                            <span style={{ fontSize: 11, fontWeight: 600, color: dev.role === 'QA Member' ? '#0284C7' : '#4F46E5', background: dev.role === 'QA Member' ? '#E0F2FE' : '#EEF2FF', padding: '1px 6px', borderRadius: 4 }}>
                              {dev.role || 'Member'}
                            </span>
                          </strong>
                          <span>{dev.email}</span>
                          {isAlreadyAssigned && <span className="pld-tag-already">Already on Project</span>}
                        </div>
                      </div>
                    );
                  })}
                </div>

                <div className="pld-notes-input-wrap">
                  <label htmlFor="pld-assignment-notes">Assignment Notes / Role Focus (Optional)</label>
                  <input
                    id="pld-assignment-notes"
                    type="text"
                    className="rbt-input"
                    placeholder="e.g. Frontend bug fixes, API endpoint investigation"
                    autoComplete="off"
                    maxLength={120}
                    value={devAssignmentNotes}
                    onChange={(e) => setDevAssignmentNotes(e.target.value)}
                  />
                </div>

                <div className="pld-modal-actions">
                  <button
                    id="pld-dev-modal-done-btn"
                    type="button"
                    className="rbt-btn-cancel"
                    onClick={() => setDevModalProject(null)}
                  >
                    Done
                  </button>
                  <button
                    id="pld-dev-modal-assign-submit-btn"
                    type="submit"
                    className="rbt-btn-submit"
                    disabled={selectedDevIdsToAssign.length === 0 || assigningDevsLoading}
                  >
                    <UserPlus size={15} />
                    <span>{assigningDevsLoading ? 'Assigning...' : `Assign ${selectedDevIdsToAssign.length} Developer(s)`}</span>
                  </button>
                </div>
              </form>
            </div>
          </div>
        </div>
      )}

      {/* Ready for Deployment Request Modal */}
      {deployModalProject && (
        <div
          id="pld-deploy-modal-overlay"
          className="modal-overlay"
          onMouseDown={(e) => e.target === e.currentTarget && setDeployModalProject(null)}
        >
          <div id="pld-deploy-modal" className="pld-modal-card" role="dialog" aria-modal="true" style={{ maxWidth: '540px' }}>
            <div className="pld-modal-header">
              <div>
                <h2 id="pld-deploy-modal-title">Request Deployment Approval</h2>
                <p>
                  {deployModalProject.name} ({deployModalProject.project_code})
                </p>
              </div>
              <button
                id="pld-deploy-modal-close-btn"
                type="button"
                className="pld-modal-close"
                onClick={() => setDeployModalProject(null)}
                aria-label="Close modal"
              >
                <X size={18} />
              </button>
            </div>

            <div className="pld-modal-body">
              {deployError && (
                <div className="pld-alert error">
                  <AlertCircle size={15} /> {deployError}
                </div>
              )}
              {deploySuccess && (
                <div className="pld-alert success">
                  <CheckCircle2 size={15} /> {deploySuccess}
                </div>
              )}

              {deployModalProject.latest_deployment_request_status && (
                <div
                  style={{
                    marginBottom: '14px',
                    padding: '10px 14px',
                    borderRadius: '10px',
                    background: '#EFF6FF',
                    border: '1px solid #DBEAFE',
                    fontSize: '0.84rem',
                    color: '#1E3A8A'
                  }}
                >
                  Latest request ({deployModalProject.latest_deployment_request_code}):{' '}
                  <strong>{deployModalProject.latest_deployment_request_status}</strong>
                </div>
              )}

              <form id="pld-deploy-form" onSubmit={handleSubmitDeployRequest} className="pld-assign-form">
                <div className="pld-notes-input-wrap" style={{ marginBottom: '12px' }}>
                  <label htmlFor="pld-deploy-priority">Priority</label>
                  <CustomSelect
                    id="pld-deploy-priority"
                    value={deployPriority}
                    onChange={setDeployPriority}
                    options={[
                      { value: 'Critical', label: 'Critical' },
                      { value: 'High', label: 'High' },
                      { value: 'Medium', label: 'Medium' },
                      { value: 'Low', label: 'Low' }
                    ]}
                    variant="form"
                  />
                </div>

                <div className="pld-notes-input-wrap">
                  <label htmlFor="pld-deploy-notes">Message for QA Lead</label>
                  <input
                    id="pld-deploy-notes"
                    type="text"
                    className="rbt-input"
                    placeholder="The project is ready for Deployment."
                    autoComplete="off"
                    maxLength={250}
                    value={deployNotes}
                    onChange={(e) => setDeployNotes(e.target.value)}
                  />
                </div>

                <div className="pld-modal-actions">
                  <button
                    id="pld-deploy-cancel-btn"
                    type="button"
                    className="rbt-btn-cancel"
                    onClick={() => setDeployModalProject(null)}
                  >
                    Close
                  </button>
                  <button
                    id="pld-deploy-submit-btn"
                    type="submit"
                    className="rbt-btn-submit"
                    disabled={
                      deploySubmitting ||
                      deployModalProject.latest_deployment_request_status === 'Pending' ||
                      Boolean(deploySuccess)
                    }
                  >
                    <Rocket size={15} />
                    <span>
                      {deploySubmitting
                        ? 'Sending...'
                        : deployModalProject.latest_deployment_request_status === 'Pending'
                          ? 'Pending QA Lead Approval'
                          : 'Send to QA Lead'}
                    </span>
                  </button>
                </div>
              </form>
            </div>
          </div>
        </div>
      )}

      {/* Ticket Preview & Management Modal */}
      {selectedTicketId && (
        <TicketDetailModal
          isOpen={Boolean(selectedTicketId)}
          onClose={() => setSelectedTicketId(null)}
          ticketId={selectedTicketId}
          userRole="Project Lead"
          onTicketUpdated={() => {
            fetchTickets();
            fetchDashboardStats();
          }}
        />
      )}
    </div>
  );
}
