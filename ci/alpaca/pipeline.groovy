// Shared steps for Alpaca jobs. Loaded after checkout, from ci/alpaca on main.
// The lua() helper stays in each Jenkinsfile: lightweight checkout has only that file
// until the workspace is checked out, and the first cleanup runs before checkout.

def lua(Map opts = [:], String scriptPath) {
    def args = (opts.args ?: '').toString().trim()
    def returnStatus = opts.returnStatus == true
    def command = args ? "lua \"${scriptPath}\" ${args}" : "lua \"${scriptPath}\""
    if (isUnix()) {
        return sh(script: command, returnStatus: returnStatus)
    }
    return bat(script: command, returnStatus: returnStatus)
}

def clearSkip() {
    if (fileExists('ci/alpaca/clear-skip.lua')) {
        lua('ci/alpaca/clear-skip.lua')
    }
}

def clearShallowLock() {
    if (fileExists('ci/alpaca/clear-shallow-lock.lua')) {
        lua('ci/alpaca/clear-shallow-lock.lua')
        return
    }
    if (!fileExists('.git/shallow.lock')) {
        return
    }
    if (isUnix()) {
        sh(script: 'rm -f .git/shallow.lock', returnStatus: true)
    } else {
        bat(script: 'del /f /q .git\\shallow.lock', returnStatus: true)
    }
}

def commitFeelings() {
    if (!env.ALPACA_BRANCH || !env.ALPACA_CREDENTIAL || !env.ALPACA_AGENT) {
        return
    }
    def committed = 1
    def notes = 1
    withCredentials([gitUsernamePassword(credentialsId: env.ALPACA_CREDENTIAL, gitToolName: 'Default')]) {
        committed = lua(returnStatus: true, 'ci/alpaca/commit-feelings.lua')
        notes = lua(returnStatus: true, 'ci/alpaca/commit-notes.lua')
    }
    if (notes != 0 && notes != 2) {
        echo "notes commit failed: ${notes}"
    }
    if (committed != 0 && committed != 2) {
        echo "feelings commit failed: ${committed}"
    }
}

def commitNotes() {
    if (!env.ALPACA_CREDENTIAL || !env.ALPACA_AGENT) {
        return
    }
    def notes = 1
    withCredentials([gitUsernamePassword(credentialsId: env.ALPACA_CREDENTIAL, gitToolName: 'Default')]) {
        notes = lua(returnStatus: true, 'ci/alpaca/commit-notes.lua')
    }
    if (notes != 0 && notes != 2) {
        echo "notes commit failed: ${notes}"
    }
}

def readLog(String jobName, int number, int count) {
    def ref = jobName + '#' + number
    try {
        def run = build job: '/Alpaca/AlpacaLog', wait: true, propagate: false, parameters: [
            string(name: 'REPORT_JOB', value: jobName),
            string(name: 'REPORT_NUMBER', value: number.toString())
        ]
        if (run.result == 'SUCCESS') {
            def report = run.getBuildVariables()['ALPACA_REPORT'] ?: ''
            if (report.startsWith(ref + '\n')) return report
        }
    } catch (org.jenkinsci.plugins.workflow.steps.FlowInterruptedException err) {
        throw err
    } catch (err) {
        echo 'AlpacaLog unavailable'
    }
    return ref + '\nReport unavailable'
}

def prepareReports() {
    def path = 'ci/alpaca/out/report-refs.txt'
    if (!fileExists(path)) return
    def refs = readFile(path).trim().split(/\r?\n/)
    for (int i = 0; i < refs.size() && i < 4; i++) {
        def ref = refs[i]
        if (!ref) continue
        if (!(ref ==~ /[A-Za-z0-9_\/]{1,128}#[1-9][0-9]{0,8}/)) error 'Invalid report reference'
        def parts = ref.split('#')
        def report = readLog(parts[0], parts[1].toInteger(), 200)
        writeFile file: "ci/alpaca/out/report-${i+1}.txt", text: report, encoding: 'UTF-8'
    }
}

def decryptSecrets() {
    withCredentials([string(credentialsId: 'gpgkey', variable: 'GPGKEY')]) {
        def code
        if (isUnix()) {
            code = sh(returnStatus: true, script: 'gpg --quiet --batch --yes --decrypt --passphrase="$GPGKEY" --output ./data.sqlite ./data.sqlite.gpg')
        } else {
            code = bat(returnStatus: true, encoding: 'UTF-8', script: 'gpg --quiet --batch --yes --decrypt --passphrase="%GPGKEY%" --output ./data.sqlite ./data.sqlite.gpg')
        }
        if (code != 0) {
            error "Could not decrypt data.sqlite: ${code}"
        }
    }
}

def brief(String summary) {
    def picked = []
    for (line in summary.replace('\uFEFF', '').split(/\r?\n/)) {
        def row = line.trim()
        if (!row) {
            continue
        }
        if (row.startsWith('OPITest/') || row == '---' || row.contains('ERROR in test ') || row.contains('Timeout has been exceeded') || row.contains('Setting overall build result') || row.startsWith('Finished:') || row.contains('did not start') || row.startsWith('invalid:')) {
            picked << line
        }
        if (picked.size() >= 80) {
            break
        }
    }
    if (!picked.isEmpty()) {
        return picked.join('\n')
    }
    if (summary.length() > 2000) {
        return summary.substring(summary.length() - 2000)
    }
    return summary
}

def ghStatus(String scriptPath, String args = '', boolean allowIdle = false) {
    def status = 1
    for (int attempt = 1; attempt <= 4; attempt++) {
        withCredentials([usernamePassword(credentialsId: env.ALPACA_CREDENTIAL, usernameVariable: 'ALPACA_GH_USER', passwordVariable: 'GH_TOKEN')]) {
            status = lua(args: args, returnStatus: true, scriptPath)
        }
        if (status == 0 || status == 2 || (allowIdle && status == 3)) {
            return status
        }
        echo "gh attempt ${attempt} failed with ${status}"
        if (attempt < 4) {
            sleep(time: 15 * attempt, unit: 'SECONDS')
        }
    }
    return status
}

def gh(String scriptPath, String args = '') {
    def status = ghStatus(scriptPath, args)
    if (status != 0) {
        error "gh step failed: ${status}"
    }
}

def useMainScripts() {
    bat 'git update-index --no-skip-worktree -- ci/alpaca/bsl-build.groovy ci/alpaca/fill-dict.groovy'
    bat 'git checkout -f origin/main -- ci/alpaca/bsl-build.groovy ci/alpaca/fill-dict.groovy'
}

// T3 project overrides and provider environments are shared across jobs.
// Bind credentials only to preparation and remove plaintext before any push.
def runAgent() {
    def mode = readFile('ci/alpaca/out/mode.txt').trim()
    def labels = (env.NODE_LABELS ?: '').tokenize()
    if (mode == 'maintenance') {
        if (env.JOB_NAME != 'Alpaca/Nikita/AlpacaAdmin' || env.ALPACA_AGENT != 'nikita' ||
            !labels.contains('alpaca-admin') || labels.contains('alpaca-isolated')) error 'Invalid maintenance node'
    } else {
        if (!labels.contains('alpaca-isolated') || labels.contains('alpaca-admin') ||
            env.NODE_NAME in ['master', 'built-in'] || labels.contains('built-in')) error 'Isolated worker required'
        lua('ci/alpaca/check-worker.lua')
        prepareReports()
    }
    def localTests = mode in ['edit', 'confirm']
    lua(args: 'acquire', 'ci/alpaca/lease.lua')
    try {
        lua('ci/alpaca/prepare-mcp.lua')
        if (localTests) decryptSecrets()
        return lua(args: 'ci/alpaca/out/task.md', returnStatus: true, 'ci/alpaca/run-t3.lua')
    } finally {
        try {
            if (localTests) lua('ci/alpaca/clear-secrets.lua')
        } finally {
            try {
                lua('ci/alpaca/scrub-t3.lua')
            } finally {
                lua(args: 'release', 'ci/alpaca/lease.lua')
            }
        }
    }
}

// A failed session keeps the comment the agent already queued: the verdict
// survives and the failure is appended. Without a queue the static text is used.
def failureComment(String fallback, int code) {
    if (fileExists('ci/alpaca/out/say-queued.txt') && fileExists('ci/alpaca/out/comment.md')) {
        def existing = readFile('ci/alpaca/out/comment.md').replace('\uFEFF', '')
        writeFile file: 'ci/alpaca/out/comment.md', text: existing + "\n\nСессия агента в T3 Code завершилась с кодом ${code} после этого комментария. Новый цикл не запущен.\n"
        return
    }
    writeFile file: 'ci/alpaca/out/comment.md', text: fallback
}

// Work and Test run on separate VMs. Jenkins owns the lease across both jobs.
def withDatabase(boolean required, Closure body) {
    if (!required) return body()
    lock(resource: 'alpaca-yaxunit') {
        env.ALPACA_DB_LOCKED = 'true'
        try {
            body()
        } finally {
            env.ALPACA_DB_READY = ''
            env.ALPACA_DB_LOCKED = 'false'
        }
    }
}

def verificationPlan() {
    def plan = readFile('ci/alpaca/out/verification.txt').trim()
    if (!(plan ==~ /(none|server) (none|finish|retest)/)) error 'Invalid verification plan'
    def requested = fileExists('ci/alpaca/out/yaxunit.txt')
    if (requested && readFile('ci/alpaca/out/yaxunit.txt').trim() != 'server') error 'Invalid YAxUnit request'
    env.ALPACA_PLATFORM = requested || plan.startsWith('server ') ? 'server' : 'none'
    return [requested: requested, finish: plan.endsWith(' finish'), retest: plan.endsWith(' retest')]
}

// One test-run loop for Work and Test: each RU job plus its EN pair, a summary
// file with failure logs, invalid-name and did-not-start handling.
def runTestJobs(List jobs, String branch, String addins) {
    if (!jobs || jobs.any { !(it ==~ /^OPITest\/(OpiFullTest|OpiSplitTests\/[A-Za-z0-9]+)\/OpiOsWinRu$/) }) {
        error 'Invalid OneScript RU test selection'
    }
    if (env.ALPACA_PLATFORM == 'server' && (env.ALPACA_DB_LOCKED != 'true' || env.ALPACA_DB_READY != branch)) {
        error 'Server YAxUnit requires a successful database update for this branch'
    }
    def expanded = []
    for (int i = 0; i < jobs.size(); i++) {
        def jobName = jobs[i]
        if (expanded.contains(jobName)) {
            continue
        }
        def platforms = ['Os']
        if (env.ALPACA_PLATFORM == 'server') platforms << '1c'
        for (def platform in platforms) {
            for (def language in ['Ru','En']) {
                expanded << jobName.replace('OpiOsWinRu', "Opi${platform}Win${language}".toString())
            }
        }
    }
    def summaryFile = 'ci/alpaca/out/tests-summary.md'
    writeFile file: summaryFile, text: ''
    def links = ''
    def blockNote = ''
    def anyFailed = false
    def blocked = false
    for (int i = 0; i < expanded.size(); i++) {
        def jobName = expanded[i].replace('\uFEFF', '').trim()
        if (!(jobName ==~ /^OPITest\/Opi(FullTest|SplitTests)\/[A-Za-z0-9_.\/]+$/)) {
            blocked = true
            blockNote = "invalid: ${jobName}\n"
            writeFile file: summaryFile, text: readFile(summaryFile) + blockNote
            break
        }
        try {
            def testRun = build job: jobName, wait: true, propagate: false, parameters: [
                [$class: 'StringParameterValue', name: 'BRANCH', value: branch],
                [$class: 'StringParameterValue', name: 'ADDINS_BRANCH', value: addins]
            ]
            def result = testRun.result ?: 'UNKNOWN'
            def link = "${jobName} ${result} ${testRun.absoluteUrl}\n"
            links += link
            def chunk = link
            if (result != 'SUCCESS') {
                anyFailed = true
                chunk += readLog(jobName, testRun.number as int, 200) + "\n"
            }
            def current = readFile(summaryFile) + chunk
            if (current.length() > 150000) {
                current = "...\n" + current.substring(current.length() - 150000)
            }
            writeFile file: summaryFile, text: current
        } catch (org.jenkinsci.plugins.workflow.steps.FlowInterruptedException err) {
            throw err
        } catch (err) {
            blocked = true
            blockNote = "${jobName} did not start: ${err}\n"
            writeFile file: summaryFile, text: readFile(summaryFile) + blockNote
            break
        }
    }
    env.ALPACA_TEST_LINKS = links
    return [anyFailed: anyFailed, blocked: blocked, links: links, blockNote: blockNote, summaryFile: summaryFile]
}

return this
