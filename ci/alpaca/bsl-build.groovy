// Shared build for agents that commit BSL.
// OpiMain inside BigFloppa rewrites the OneScript and English mirrors from src/ru/BSL.
// OneScript tests read those mirrors, so a BSL edit is invisible until this build pushes.
// Empty dictionary values stop the build first: fill-dict.groovy must run before it.

def startBuild(boolean intermediate = false, String branch = '', String addins = '') {
    branch = branch ?: env.ALPACA_BRANCH
    addins = addins ?: env.ALPACA_ADDINS
    env.ALPACA_DB_READY = ''
    def platform = env.ALPACA_PLATFORM ?: 'none'
    if (!(platform in ['server','none'])) error 'Invalid verification platform'
    def light = intermediate && (branch ==~ /alpaca\/[0-9]+/)
    env.ALPACA_LIGHT = light.toString()
    echo "Alpaca build: platform=${platform} light=${light}"
    def run = build(
        job: 'BigFloppa',
        wait: true,
        propagate: false,
        parameters: [
            [$class: 'StringParameterValue', name: 'BRANCH', value: branch],
            [$class: 'StringParameterValue', name: 'ADDINS_BRANCH', value: addins],
            [$class: 'BooleanParameterValue', name: 'UPLOAD_ARTIFACTS', value: false],
            [$class: 'BooleanParameterValue', name: 'SKIP_DB_UPDATE', value: platform == 'none'],
            [$class: 'BooleanParameterValue', name: 'ALPACA_LIGHT', value: light]
        ])
    if (platform == 'server' && run.result == 'SUCCESS') env.ALPACA_DB_READY = branch
    return run
}

// Complete only the deferred stages when Polina accepts an unchanged branch.
def finishBuild() {
    def run
    for (def jobName in ['OpiBuild/OpiRelease', 'OpiDocs/OpiDocsTestRu', 'OpiDocs/OpiDocsTestEn']) {
        def args = [
            [$class: 'StringParameterValue', name: 'BRANCH', value: env.ALPACA_BRANCH],
            [$class: 'StringParameterValue', name: 'ADDINS_BRANCH', value: env.ALPACA_ADDINS]
        ]
        if (jobName == 'OpiBuild/OpiRelease') {
            args << [$class: 'BooleanParameterValue', name: 'UPLOAD_ARTIFACTS', value: false]
        }
        run = build(job: jobName, wait: true, propagate: false, parameters: args)
        if (run.result != 'SUCCESS') break
    }
    return run
}

return this
