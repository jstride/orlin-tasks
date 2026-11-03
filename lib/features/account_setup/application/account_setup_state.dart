import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';

enum AccountSetupStatus { editing, submitting, blocked, connected }

const defaultAccountDisplayName = 'Default';

class AccountSetupState {
  const AccountSetupState({
    this.status = AccountSetupStatus.editing,
    this.displayName = defaultAccountDisplayName,
    this.serverUrl = '',
    this.username = '',
    this.errorMessage,
    this.successMessage,
    this.taskCollections = const [],
    this.tasks = const [],
  });

  final AccountSetupStatus status;
  final String displayName;
  final String serverUrl;
  final String username;
  final String? errorMessage;
  final String? successMessage;
  final List<TaskCollection> taskCollections;
  final List<Task> tasks;

  bool get isSubmitting => status == AccountSetupStatus.submitting;

  AccountSetupState copyWith({
    AccountSetupStatus? status,
    String? displayName,
    String? serverUrl,
    String? username,
    String? errorMessage,
    String? successMessage,
    List<TaskCollection>? taskCollections,
    List<Task>? tasks,
    bool clearErrorMessage = false,
    bool clearSuccessMessage = false,
    bool clearTaskData = false,
  }) {
    return AccountSetupState(
      status: status ?? this.status,
      displayName: displayName ?? this.displayName,
      serverUrl: serverUrl ?? this.serverUrl,
      username: username ?? this.username,
      errorMessage: clearErrorMessage
          ? null
          : errorMessage ?? this.errorMessage,
      successMessage: clearSuccessMessage
          ? null
          : successMessage ?? this.successMessage,
      taskCollections: clearTaskData
          ? const []
          : taskCollections ?? this.taskCollections,
      tasks: clearTaskData ? const [] : tasks ?? this.tasks,
    );
  }
}
