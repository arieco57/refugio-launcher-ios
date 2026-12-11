// Finding out why a game does not open (Sources/Diag.swift).
// stdout and stderr -> a new file at path
void diag_log_to(const char* path);
// call once from the main thread
void diag_init(void);
// writes the main thread's call stack to stderr, from any thread
void diag_dump_main(void);
