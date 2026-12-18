// Run with Groovy from the repository root. No Jenkins calls.
def calls = []
def leases = []
def files = [:]
def env = [ALPACA_BRANCH:'alpaca/144', ALPACA_ADDINS:'addins-alpaca-144']
def params = [ALPACA_LIGHT:true, UPLOAD_ARTIFACTS:false]
def fail
def shell = new GroovyShell(new Binding([
    env:env, params:params, isUnix:{ false }, bat:{ leases << it.script }, echo:{}, error:{ throw new IllegalStateException(it) },
    fileExists:{ files.containsKey(it) }, readFile:{ files[it] }, writeFile:{ files[it.file] = it.text },
    build:{ args ->
        calls << args
        [result:args.job == fail ? 'FAILURE' : 'SUCCESS', absoluteUrl:'mock']
    }
]))
shell.parse('package org.jenkinsci.plugins.workflow.steps; class FlowInterruptedException extends Exception {}')
def loadScript = { shell.parse(new File(it)) }
def builder = loadScript('ci/alpaca/bsl-build.groovy')
def pipe = loadScript('ci/alpaca/pipeline.groovy')
def big = loadScript('ci/pipelines/big_floppa.jenkinsfile')
loadScript('ci/pipelines/alpaca_work.jenkinsfile')
loadScript('ci/pipelines/alpaca_test.jenkinsfile')
env.TARGET_BRANCH = 'main'
assert !big.deferPackaging()
env.TARGET_BRANCH = env.ALPACA_BRANCH
assert big.deferPackaging()
params.UPLOAD_ARTIFACTS = true
assert !big.deferPackaging()
def base = 'OPITest/OpiSplitTests/VK/'
def jobs = [base + 'OpiOsWinRu']
def run = { pipe.runTestJobs(jobs, env.ALPACA_BRANCH, env.ALPACA_ADDINS) }
def flag = { name -> calls[0].parameters.find { it.name == name }.value }
files['ci/alpaca/out/verification.txt'] = 'none none'
assert !pipe.verificationPlan().requested
builder.startBuild(true)
assert flag('SKIP_DB_UPDATE') && flag('ALPACA_LIGHT')
run()
assert calls*.job == ['BigFloppa', base+'OpiOsWinRu', base+'OpiOsWinEn']
files['ci/alpaca/out/yaxunit.txt'] = 'server'
assert pipe.verificationPlan().requested
files.remove('ci/alpaca/out/yaxunit.txt')
files['ci/alpaca/out/verification.txt'] = 'server finish'
assert pipe.verificationPlan().finish
assert env.ALPACA_PLATFORM == 'server'
pipe.withDatabase(true) {
    assert env.ALPACA_DB_LOCKED == 'true'
    for (def failure in ['BigFloppa', null]) {
        calls.clear()
        fail = failure
        builder.startBuild(true)
        assert !flag('SKIP_DB_UPDATE')
        if (failure) {
            try { run(); assert false } catch (IllegalStateException expected) {}
            assert calls.size() == 1
        } else {
            assert !run().anyFailed
            assert calls*.job == ['BigFloppa', base+'OpiOsWinRu', base+'OpiOsWinEn', base+'Opi1cWinRu', base+'Opi1cWinEn']
        }
    }
    calls.clear()
    builder.startBuild(false, 'main', 'addins')
    assert flag('BRANCH') == 'main' && !flag('SKIP_DB_UPDATE') && !flag('ALPACA_LIGHT')
    try { run(); assert false } catch (IllegalStateException expected) {}
    calls.clear()
}
assert env.ALPACA_DB_LOCKED == 'false'
def pair = ['acquire', 'release'].collect { 'lua "ci/alpaca/lease.lua" ' + it + ' yaxunit' }
assert leases == pair
pipe.withDatabase(false) { assert leases == pair }
try {
    pipe.withDatabase(true) { throw new IllegalStateException('interrupted') }
} catch (IllegalStateException expected) { assert expected.message == 'interrupted' }
assert leases == pair + pair
assert env.ALPACA_DB_LOCKED == 'false'
files['ci/alpaca/out/mode.txt'] = 'maintenance'
env.ALPACA_AGENT = 'nikita'
env.JOB_NAME = 'Alpaca/Nikita/AlpacaPipelines'
try { pipe.runAgent(); assert false } catch (IllegalStateException expected) {
    assert expected.message == 'Invalid maintenance job or agent'
}
builder.finishBuild()
assert !flag('UPLOAD_ARTIFACTS')
assert calls*.job == ['OpiBuild/OpiRelease','OpiDocs/OpiDocsTestRu','OpiDocs/OpiDocsTestEn']
calls.clear()
fail = 'OpiBuild/OpiRelease'
assert builder.finishBuild().result == 'FAILURE'
assert calls.size() == 1
println 'Alpaca verification checks passed'
