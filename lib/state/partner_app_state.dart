import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/job_models.dart';

enum GpsErrorFrequency { low, medium, high }

/// Shared in-memory app state for the Partner app demo — jobs, wallet,
/// online status and GPS-error simulation config. Mirrors the single
/// global JS state object from the reference HTML mockup.
class PartnerAppState extends ChangeNotifier {
  static const _keyOnboardingCompleted = 'onboarding_completed';
  static const _keyDigilockerStepDone = 'digilocker_step_done';
  static const _keyCategoriesStepDone = 'categories_step_done';
  static const _keySelfieStepDone = 'selfie_step_done';

  List<Job> jobs = sampleJobs();
  bool isOnline = true;
  int walletBalance = 14280;
  int todayEarnings = 2850;
  GpsErrorFrequency errorFrequency = GpsErrorFrequency.low;
  final List<TrackingError> activeTrackingErrors = [];

  bool onboardingCompleted = false;

  // Each step is tracked independently - completing one never implies the
  // others are done. Onboarding progress is derived from how many of these
  // are actually true, each only ever set after the backend confirms that
  // specific step (DigiLocker connected, categories saved, selfie
  // approved) - never optimistically.
  bool digilockerStepDone = false;
  bool categoriesStepDone = false;
  bool selfieStepDone = false;

  int get onboardingProgress {
    final done = [digilockerStepDone, categoriesStepDone, selfieStepDone].where((d) => d).length;
    return (done * 100 / 3).round();
  }

  final Random _random = Random();

  Job? jobById(int id) {
    try {
      return jobs.firstWhere((j) => j.id == id);
    } catch (_) {
      return null;
    }
  }

  List<Job> get newJobs => jobs.where((j) => j.status == JobStatus.newJob).toList();
  List<Job> get upcomingJobs =>
      jobs.where((j) => j.status == JobStatus.accepted || j.status == JobStatus.inProgress).toList();

  void toggleOnline() {
    isOnline = !isOnline;
    notifyListeners();
  }

  bool acceptJob(int jobId) {
    final job = jobById(jobId);
    if (job == null || job.status != JobStatus.newJob) return false;
    job.status = JobStatus.accepted;
    notifyListeners();
    return true;
  }

  void rejectJob(int jobId) {
    final job = jobById(jobId);
    if (job == null) return;
    job.status = JobStatus.cancelled;
    notifyListeners();
  }

  void startJob(int jobId) {
    final job = jobById(jobId);
    if (job == null) return;
    job.status = JobStatus.inProgress;
    notifyListeners();
  }

  void setBeforePhoto(int jobId, String url) {
    final job = jobById(jobId);
    if (job == null) return;
    job.beforePhoto = url;
    notifyListeners();
  }

  void setAfterPhoto(int jobId, String url) {
    final job = jobById(jobId);
    if (job == null) return;
    job.afterPhoto = url;
    notifyListeners();
  }

  /// Returns true if OTP accepted and job completed.
  bool completeJob(int jobId, String otp) {
    final job = jobById(jobId);
    if (job == null) return false;
    if (otp.trim().length != 6) return false;
    job.status = JobStatus.completed;
    job.otp = otp.trim();
    todayEarnings += job.amount;
    walletBalance += job.amount;
    notifyListeners();
    return true;
  }

  void rateJob(int jobId, int rating) {
    final job = jobById(jobId);
    if (job == null) return;
    job.rating = rating;
    notifyListeners();
  }

  bool withdraw(int amount) {
    if (amount < 100 || amount > walletBalance) return false;
    walletBalance -= amount;
    notifyListeners();
    return true;
  }

  void setErrorFrequency(GpsErrorFrequency freq) {
    errorFrequency = freq;
    notifyListeners();
  }

  void recordTrackingError(int jobId, String service, String errorType) {
    activeTrackingErrors.add(TrackingError(
      jobId: jobId,
      service: service,
      errorType: errorType,
      timestamp: DateTime.now().toIso8601String(),
    ));
  }

  void clearTrackingErrors() {
    activeTrackingErrors.clear();
    notifyListeners();
  }

  /// Returns a random GPS error to surface, or null if none should fire this tick.
  GpsErrorType? maybeSimulateGpsError(int jobId) {
    final job = jobById(jobId);
    if (job == null || job.status != JobStatus.inProgress) return null;

    double chance = switch (errorFrequency) {
      GpsErrorFrequency.low => 0.15,
      GpsErrorFrequency.medium => 0.35,
      GpsErrorFrequency.high => 0.65,
    };
    if (job.service == 'Water Purifier') chance += 0.25;

    if (_random.nextDouble() > chance) return null;

    final err = gpsErrorTypes[_random.nextInt(gpsErrorTypes.length)];
    recordTrackingError(jobId, job.service, err.type);
    return err;
  }

  /// Loads persisted onboarding progress, if any. Call once at app startup
  /// before the router is built, so a vendor who restarts the app mid- (or
  /// post-) onboarding doesn't lose that progress.
  Future<void> restore() async {
    final prefs = await SharedPreferences.getInstance();
    onboardingCompleted = prefs.getBool(_keyOnboardingCompleted) ?? false;
    digilockerStepDone = prefs.getBool(_keyDigilockerStepDone) ?? false;
    categoriesStepDone = prefs.getBool(_keyCategoriesStepDone) ?? false;
    selfieStepDone = prefs.getBool(_keySelfieStepDone) ?? false;
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyOnboardingCompleted, onboardingCompleted);
    await prefs.setBool(_keyDigilockerStepDone, digilockerStepDone);
    await prefs.setBool(_keyCategoriesStepDone, categoriesStepDone);
    await prefs.setBool(_keySelfieStepDone, selfieStepDone);
  }

  // Bank account verification is not part of onboarding - it's gated behind
  // the first withdrawal instead (see EarningsTab), so vendors can onboard
  // and start getting matched to jobs immediately without waiting on
  // RazorpayX approval.
  void completeOnboardingStep(int step) {
    switch (step) {
      case 1: // Identity & PAN (DigiLocker)
        digilockerStepDone = true;
        break;
      case 2: // Service Categories
        categoriesStepDone = true;
        break;
      case 3: // Live Selfie Verification
        selfieStepDone = true;
        break;
    }
    notifyListeners();
    _persist();
  }

  void finishOnboarding() {
    onboardingCompleted = true;
    notifyListeners();
    _persist();
  }

  /// Called on logout so the next login starts from a clean slate instead
  /// of remembering this session's onboarding progress.
  void resetSession() {
    onboardingCompleted = false;
    digilockerStepDone = false;
    categoriesStepDone = false;
    selfieStepDone = false;
    notifyListeners();
    _persist();
  }
}

/// Single shared instance for the whole app session, mirroring the JS globals.
final partnerAppState = PartnerAppState();
