"""Show first-login progress inside the GNOME user's own session."""
from html import escape
from pathlib import Path
import subprocess as sp
import time

STATUS = Path('/var/lib/macdora/progress')
WINDOW = ['zenity', '--title=Macdora Setup', '--width=560']
TOTAL_STEPS = 7
MONITOR_TIMEOUT_SECONDS = 3610  # Allow the setup service to run for one hour.
FINAL_STATES = {'done', 'restart'}


def ask(heading, message, yes, no, icon):
    text = f'<span size="large" weight="bold">{escape(heading)}</span>\n\n{escape(message)}'
    result = sp.run(WINDOW + ['--question', '--default-cancel', '--icon=' + icon,
                              '--text=' + text, '--ok-label=' + yes, '--cancel-label=' + no])
    return result.returncode == 0


def finish(status):
    if status in FINAL_STATES:
        if status == 'restart':
            heading = 'Restart to continue setup'
            message = 'Fedora finished updating. Save your work and restart. Macdora will continue after you sign in again.'
        else:
            heading = 'Setup complete'
            message = 'Save your work and restart your MacBook before putting it to sleep.'
        if not ask(heading, message, 'Restart now', 'Restart later', 'system-reboot-symbolic'):
            return

        # Request a normal reboot as the desktop user, respecting inhibitors.
        reboot = sp.run(['systemctl', 'reboot'])
        if reboot.returncode:
            sp.run(WINDOW + ['--error', '--text=Please restart from the GNOME system menu.'])
        return

    message = status.removeprefix('error ') + '\n\nMacdora will retry in about 15 minutes.'
    if not ask('Setup needs another attempt', message, 'View log', 'Close', 'dialog-warning-symbolic'):
        return
    log = sp.run(
        ['journalctl', '-u', 'macdora-setup.service', '-n', '500', '--no-pager', '-o', 'short-iso'],
        stdout=sp.PIPE, stderr=sp.STDOUT,
    )
    sp.run(['zenity', '--text-info', '--title=Macdora Setup Log', '--width=860',
            '--height=530', '--font=Monospace 10', '--auto-scroll'], input=log.stdout)


def send_progress(dialog, update):
    if dialog.poll() is not None:
        return
    try:
        print(update, file=dialog.stdin, flush=True)
    except BrokenPipeError:
        # Closing Zenity leaves the installer and status monitoring running.
        pass


def monitor_setup(dialog):
    previous = ''
    deadline = time.monotonic() + MONITOR_TIMEOUT_SECONDS
    while time.monotonic() < deadline:
        status = STATUS.read_text().strip()
        if status in FINAL_STATES or status.startswith('error '):
            return status
        if status != previous:
            number, _, title = status.partition(' ')
            if number.isdecimal() and title and 1 <= int(number) <= TOTAL_STEPS:
                step = int(number)
                percent = (step - 1) * 100 // TOTAL_STEPS
                # Zenity consumes one line per update. Encode line breaks in the label.
                label = (
                    f'Step {step} of {TOTAL_STEPS}&#10;'
                    f'<span size="large" weight="bold">{escape(title)}</span>&#10;&#10;'
                    'Keep the lid open. This step may take a few minutes.'
                )
                send_progress(dialog, f'# {label}\n{percent}')
            previous = status
        time.sleep(0.5)
    return None


def main():
    dialog = sp.Popen(WINDOW + ['--progress', '--no-cancel', '--auto-close',
                               '--text=Preparing Macdora…'], stdin=sp.PIPE, text=True)
    try:
        status = monitor_setup(dialog)
        if status == 'done':
            send_progress(dialog, '100')
            try:
                dialog.wait(timeout=3)
            except sp.TimeoutExpired:
                pass
    finally:
        if dialog.poll() is None:
            dialog.terminate()
            try:
                dialog.wait(timeout=3)
            except sp.TimeoutExpired:
                dialog.kill()
                dialog.wait()

    if status is not None:
        finish(status)


if __name__ == '__main__':
    main()
