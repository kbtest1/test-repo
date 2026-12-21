import { formatMissingEnvMessage, getMissingEnvVars } from './config.js';

let failed = false;

function failDeterministically(error) {
  // Both the awaited app.start() and Bolt's own socket-mode promise can reject
  // for the same bad token. Report the first one only.
  if (failed) return;
  failed = true;

  const reason = error instanceof Error ? error.message : String(error);

  // One stable line, no stack: one bad token must not print two crash shapes.
  process.exitCode = 1;

  // Print after Bolt's own socket-mode diagnostic has landed, so the app's
  // message is always the last line instead of racing it, and exit once the
  // line is flushed.
  setTimeout(() => {
    process.stderr.write(`Failed to start Slack AI Assistant: ${reason}\n`, () => {
      process.exit(1);
    });
  }, 25);
}

// Bolt's Socket Mode client can reject after app.start() has settled. Without
// this handler Node prints a raw unhandled-rejection stack instead of the line
// above, so one bad token would produce two different crash shapes.
process.on('unhandledRejection', failDeterministically);

async function main() {
  // Validate the environment before any third-party module is loaded, so a
  // clean checkout always reports the missing variable names instead of a
  // dependency stack trace.
  const missingEnvVars = getMissingEnvVars();

  if (missingEnvVars.length > 0) {
    // eslint-disable-next-line no-console
    console.error(formatMissingEnvMessage(missingEnvVars));
    // Set the code instead of exiting, so the message always flushes.
    process.exitCode = 1;
    return;
  }

  const { startApp } = await import('./app.js');

  await startApp();
}

main().catch(failDeterministically);
