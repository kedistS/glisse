#pragma once

/// Called before dispatching any app or command-line mode.
/// Exits without starting any feature if the local restriction fails.
void GLRequireLocalExecution(void);
