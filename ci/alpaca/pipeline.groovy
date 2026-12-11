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
    def out = 'ci/alpaca/out/downstream-log.txt'
    def status = lua(args: "\"${jobName}\" ${number} ${count} ${out}", returnStatus: true, 'ci/alpaca/read-log.lua')
    if (status != 0 || !fileExists(out)) {
        return "log unavailable: ${jobName} #${number} (${status})"
    }
    return readFile(out)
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

def scrubMcp() {
    if (fileExists('.cursor/mcp.json')) {
        bat 'del /q ".cursor\\mcp.json"'
    }
    if (fileExists('.cursor/cli.json')) {
        bat 'del /q ".cursor\\cli.json"'
    }
    if (fileExists('ci/alpaca/out/cursor-config/mcp.json')) {
        bat 'del /q "ci\\alpaca\\out\\cursor-config\\mcp.json"'
    }
    if (fileExists('ci/alpaca/out/jenkins-mcp.scrub')) {
        bat 'del /q "ci\\alpaca\\out\\jenkins-mcp.scrub"'
    }
}

return this
