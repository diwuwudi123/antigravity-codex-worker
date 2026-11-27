#!/usr/bin/env bash
set -euo pipefail
TEST_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export TEST_ROOT
export TEST_BASH="$BASH"
TEST_TMP="$(mktemp -d)"
trap 'rm -rf "$TEST_TMP"' EXIT
export TEST_TMP
python3 - <<'PY'
import json, os, pathlib, shutil, signal, subprocess, tempfile, time, unittest

ROOT = pathlib.Path(os.environ['TEST_ROOT'])
RUN = ROOT / 'scripts/run-codex.sh'

class WrapperTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='codex-worker-test-', dir=os.environ['TEST_TMP'])
        self.addCleanup(self.temp.cleanup)
        self.root = pathlib.Path(self.temp.name).resolve()
        self.home = self.root / 'home'
        self.agents = self.home / 'agents'
        self.agents.mkdir(parents=True)
        self.work = self.root / 'work space'
        self.work.mkdir()
        self.bin = self.root / 'bin'
        self.bin.mkdir()
        self.capture = self.root / 'capture.json'
        self.spec = self.root / 'spec.md'
        self.spec.write_text('Implement the assigned task.\n')
        self.summary = self.root / 'result.md'
        self.thread = self.root / 'thread.id'
        self.mock = self.bin / 'codex'
        self.mock.write_text('''#!/usr/bin/env python3
import json, os, pathlib, signal, subprocess, sys, time
if sys.argv[1:] == ['--version']:
    print(os.environ.get('MOCK_VERSION', 'codex-cli 1.2.3'))
    sys.exit(0)
args = sys.argv[1:]
pathlib.Path(os.environ['MOCK_CAPTURE']).write_text(json.dumps({'args':args,'stdin':sys.stdin.read(),'cwd':os.getcwd()}))
mode = os.environ.get('MOCK_MODE', 'success')
print('not json', flush=True)
print('42', flush=True)
print('[]', flush=True)
print('{broken', flush=True)
print(json.dumps({'type':'thread.started','thread_id':'thread-123'}), flush=True)
print(json.dumps({'type':'turn.completed','usage':{'input_tokens':10,'cached_input_tokens':3,'output_tokens':4}}), flush=True)
if mode == 'hang':
    child = subprocess.Popen([sys.executable, '-c', 'import os,pathlib,signal,time; signal.signal(signal.SIGTERM, signal.SIG_IGN); p=pathlib.Path(os.environ["MOCK_HEARTBEAT"]); exec("while True: p.write_text(str(time.time_ns())); time.sleep(0.02)")'])
    pathlib.Path(os.environ['MOCK_CHILD']).write_text(str(child.pid))
    time.sleep(60)
if mode == 'failure':
    for i in range(7):
        print(json.dumps({'type':'error','message':f'problem-{i}'}), flush=True)
    print(json.dumps({'type':'turn.failed','error':{'message':'nested-error'}}), flush=True)
    for i in range(25): print(f'stderr-{i}', file=sys.stderr)
    sys.exit(7)
if mode == 'usage':
    print(json.dumps({'usage':{'input_tokens':2,'output_tokens':1}}))
    print(json.dumps({'thread':[],'usage':None}))
if '--output-last-message' in args:
    pathlib.Path(args[args.index('--output-last-message')+1]).write_text('completed')
''')
        self.mock.chmod(0o755)
        git = self.bin / 'git'
        git.write_text('''#!/usr/bin/env python3
import json, os, pathlib, sys
with open(os.environ['MOCK_GIT_LOG'], 'a') as out: out.write(json.dumps(sys.argv[1:])+'\\n')
args=sys.argv[1:]
if os.environ.get('MOCK_REPO') != '1': sys.exit(128)
if 'rev-parse' in args: print('true')
elif 'status' in args: print(' M changed.txt')
elif 'diff' in args: print(' changed.txt | 1 +')
''')
        git.chmod(0o755)
        self.env = {**os.environ, 'CODEX_HOME':str(self.home), 'CODEX_WORKER_BIN':str(self.mock),
                    'MOCK_CAPTURE':str(self.capture), 'MOCK_CHILD':str(self.root/'child.pid'), 'MOCK_HEARTBEAT':str(self.root/'heartbeat'),
                    'MOCK_GIT_LOG':str(self.root/'git.log'), 'PATH':str(self.bin)+os.pathsep+os.environ['PATH']}
        self.env.pop('MOCK_MODE',None)
        self.env.pop('MOCK_REPO',None)
        for stem in ('coding-worker','unit-test-worker','code-improvement-advisor'):
            (self.agents / f'{stem}.toml').write_text(f'''name = "{stem.replace('-','_')}"
model = "fixture-model"
model_reasoning_effort = "high"
sandbox_mode = "workspace-write"
developer_instructions = "ROLE_INSTRUCTIONS"
''')

    def call(self, *args, code=0, task=False, env=None):
        base = [os.environ['TEST_BASH'], str(RUN)]
        if task:
            base += ['--work-dir',str(self.work),'--spec-file',str(self.spec),'--summary-file',str(self.summary)]
        result = subprocess.run(base+list(args), env={**self.env, **(env or {})}, capture_output=True,text=True,timeout=20)
        self.assertEqual(result.returncode,code,result.stdout+'\n'+result.stderr)
        return result

    def captured(self):
        return json.loads(self.capture.read_text())

    def test_list_agents_custom_and_invalid(self):
        (self.agents/'custom.toml').write_text('name="specialist"\nmodel="custom-model"')
        (self.agents/'bad.toml').write_text('token = "DO_NOT_PRINT_SECRET" trailing')
        result=self.call('--list-agents')
        self.assertIn('custom',result.stdout)
        self.assertIn('parse error',result.stdout)
        self.assertNotIn('DO_NOT_PRINT_SECRET',result.stdout+result.stderr)
        shutil.rmtree(self.agents)
        self.assertIn('No agents',self.call('--list-agents').stdout)

    def test_doctor_good_bad_and_missing_binary(self):
        (self.home/'config.toml').write_text('model="doctor-model"\nmodel_reasoning_effort="low"\ntoken="DO_NOT_PRINT_SECRET"')
        result=self.call('--doctor')
        self.assertIn('1.2.3',result.stdout)
        self.assertIn('agents: 3',result.stdout)
        self.assertIn('doctor-model',result.stdout)
        self.assertNotIn('DO_NOT_PRINT_SECRET',result.stdout+result.stderr)
        (self.home/'config.toml').write_text('token="DO_NOT_PRINT_SECRET" trailing')
        (self.agents/'bad.toml').write_text('token="DO_NOT_PRINT_SECRET" trailing')
        result=self.call('--doctor')
        self.assertIn('config.toml: INVALID',result.stdout)
        self.assertIn('bad.toml: INVALID',result.stdout)
        self.assertNotIn('DO_NOT_PRINT_SECRET',result.stdout+result.stderr)
        self.call('--doctor',code=2,env={'CODEX_WORKER_BIN':str(self.root/'missing')})
        result=self.call('--doctor',env={'MOCK_VERSION':'DO_NOT_PRINT_SECRET'})
        self.assertNotIn('DO_NOT_PRINT_SECRET',result.stdout+result.stderr)
        # Isolate PATH and HOME to prove missing binaries fail without using real installs.
        isolated=self.root/'isolated-bin'
        isolated.mkdir()
        (isolated/'python3').symlink_to(pathlib.Path(os.sys.executable))
        self.call('--doctor',code=1,env={'CODEX_WORKER_BIN':'','PATH':str(isolated),'HOME':str(self.root)})
        self.call('--doctor',code=127,env={'CODEX_WORKER_BIN':'','PATH':str(self.root),'HOME':str(self.root)})

    def test_coder_instructions_thread_usage_git(self):
        result=self.call('--mode','coder','--thread-file',str(self.thread),task=True,env={'MOCK_REPO':'1'})
        capture=self.captured()
        self.assertEqual(capture['cwd'],str(self.work))
        self.assertIn('ROLE_INSTRUCTIONS',capture['stdin'])
        self.assertIn(self.spec.read_text(),capture['stdin'])
        self.assertEqual(capture['args'][capture['args'].index('--model')+1],'fixture-model')
        self.assertIn('model_reasoning_effort="high"',capture['args'])
        self.assertEqual(capture['args'][capture['args'].index('--sandbox')+1],'workspace-write')
        self.assertEqual(self.thread.read_text(),'thread-123\n')
        self.assertIn('input_tokens=10 | cached_input_tokens=3 | output_tokens=4',result.stdout)
        self.assertIn('Git Status:',result.stdout)
        self.assertIn(' M changed.txt',result.stdout)
        self.assertIn(' changed.txt | 1 +',result.stdout)
        calls=[json.loads(line) for line in (self.root/'git.log').read_text().splitlines()]
        self.assertIn(['-C',str(self.work),'status','--short'],calls)
        self.assertIn(['-C',str(self.work),'diff','--stat'],calls)

    def test_resume_targets_schema_and_no_instruction_duplication(self):
        self.thread.write_text('thread-existing\n')
        schema=ROOT/'resources/review-schema.json'
        for flags, ending in [(['--resume-file',str(self.thread)],['thread-existing','-']),
                              (['--resume-thread','thread-direct'],['thread-direct','-']),
                              (['--resume-last'],['--last','-'])]:
            with self.subTest(flags=flags):
                self.call(*flags,'--output-schema',str(schema),task=True)
                capture=self.captured()
                self.assertEqual(capture['args'][:2],['exec','resume'])
                self.assertEqual(capture['args'][-2:],ending)
                self.assertEqual(capture['stdin'],self.spec.read_text())
                self.assertIn('--output-schema',capture['args'])

    def test_review_targets_structured_explicit_schema(self):
        for target in [ ['--uncommitted'],['--base','main'],['--commit','deadbeef','--title','Review title'] ]:
            with self.subTest(target=target):
                self.call('--mode','review',*target,'--structured-review','--work-dir',str(self.work),'--summary-file',str(self.summary))
                capture=self.captured()
                self.assertEqual(capture['args'][:2],['exec','review'])
                for value in target: self.assertIn(value,capture['args'])
                self.assertIn(str(ROOT/'resources/review-schema.json'),capture['args'])
                self.assertNotIn('-',capture['args'])
                self.assertEqual(capture['stdin'],'')
                self.assertNotIn('--sandbox',capture['args'])
                conflict=self.call('--mode','review',*target,'--structured-review',task=True,code=2)
                self.assertIn('cannot be combined',conflict.stderr)
        self.call('--mode','review','--structured-review',task=True)
        capture=self.captured()
        self.assertEqual(capture['args'][:2],['exec','review'])
        self.assertEqual(capture['args'][-1],'-')
        self.assertIn('code-improvement-advisor.toml',capture['stdin'])
        self.assertIn(str(ROOT/'resources/review-schema.json'),capture['args'])
        custom=self.root/'custom.json'
        custom.write_text('{}')
        self.call('--mode','review','--structured-review','--output-schema',str(custom),task=True)
        self.assertIn(str(custom),self.captured()['args'])
        self.assertEqual(self.captured()['args'][-1],'-')
        self.call('--mode','review','--work-dir',str(self.work),'--summary-file',str(self.summary),code=2)

    def test_other_modes_overrides_images_worktree(self):
        for mode in ['test','visual','research']:
            with self.subTest(mode=mode):
                result=self.call('--mode',mode,'--no-agent','--model','override','--reasoning-effort','low',
                    '--sandbox','read-only','--worktree','--skip-git-check','--image','one.png','--image','two.png',
                    '--timeout','0','--output-schema',str(ROOT/'resources/review-schema.json'),task=True,env={'MOCK_REPO':'1'})
                capture=self.captured()
                for value in ['override','model_reasoning_effort="low"','--worktree','--skip-git-repo-check','one.png','two.png','--output-schema']:
                    self.assertIn(value,capture['args'])
                self.assertEqual(capture['stdin'],self.spec.read_text())
                self.assertEqual('Git Status:' in result.stdout,mode!='research')
        self.call('--agent','coding_worker',task=True)
        self.assertIn('ROLE_INSTRUCTIONS',self.captured()['stdin'])
        self.call('--agent','not-installed',task=True)
        self.assertEqual(self.captured()['stdin'],self.spec.read_text())

    def test_failure_summary_and_usage_total(self):
        result=self.call(task=True,code=7,env={'MOCK_MODE':'failure'})
        self.assertNotIn('Error   : problem-0',result.stderr)
        self.assertNotIn('Error   : problem-2',result.stderr)
        self.assertIn('Error   : problem-3',result.stderr)
        self.assertIn('nested-error',result.stderr)
        self.assertNotIn('stderr-4\n',result.stderr)
        self.assertIn('stderr-5\n',result.stderr)
        self.assertIn('stderr-24\n',result.stderr)
        result=self.call(task=True,env={'MOCK_MODE':'usage'})
        self.assertIn('input_tokens=12',result.stdout)
        self.assertIn('output_tokens=5',result.stdout)

    def test_timeout_kills_descendant_after_parent_exits(self):
        started=time.monotonic()
        result=self.call('--timeout','1',task=True,code=124,env={'MOCK_MODE':'hang'})
        self.assertIn('Timeout after 1s',result.stderr)
        self.assertLess(time.monotonic()-started,12)
        pid=int((self.root/'child.pid').read_text())
        # A stopped heartbeat proves the descendant cannot keep executing, even before reaping.
        heartbeat=self.root/'heartbeat'
        try:
            before=heartbeat.read_text()
            time.sleep(0.2)
            self.assertEqual(heartbeat.read_text(),before,'descendant is still executing')
        finally:
            try: os.kill(pid,signal.SIGKILL)
            except ProcessLookupError: pass
        self.assertTrue(pathlib.Path(str(self.summary)+'.events.jsonl').exists())

    def test_clean_groups_hyphenated_ids_and_symlinks(self):
        artifacts=self.work/'.codex-tasks'
        artifacts.mkdir()
        names=['old-feature-spec.md','old-feature-summary.md.events.jsonl','old-feature.thread','old-feature-rework-1.md',
               'new-feature-spec.md','new-feature-summary.md','new-feature.thread']
        for index,name in enumerate(names):
            path=artifacts/name
            path.write_text('artifact')
            os.utime(path,(100+index,100+index))
        result=self.call('--clean','--keep','1','--work-dir',str(self.work))
        self.assertIn('removed 4 files',result.stdout)
        self.assertEqual(sorted(p.name for p in artifacts.iterdir()),sorted(names[4:]))
        outside=self.root/'outside'
        outside.mkdir()
        (outside/'preserved').write_text('keep')
        (artifacts/'linked').symlink_to(outside,target_is_directory=True)
        (artifacts/'nested').mkdir()
        (artifacts/'nested'/'file').write_text('nested')
        self.call('--clean','--keep','0','--work-dir',str(self.work))
        self.assertEqual(list(artifacts.iterdir()),[])
        self.assertTrue((outside/'preserved').exists())
        artifacts.rmdir()
        artifacts.symlink_to(outside,target_is_directory=True)
        self.call('--clean','--work-dir',str(self.work),code=1)
        self.assertTrue((outside/'preserved').exists())
        artifacts.unlink()
        self.assertIn('removed 0',self.call('--clean','--work-dir',str(self.work)).stdout)

    def test_clean_default_keep_and_empty_agents(self):
        artifacts=self.work/'.codex-tasks'
        artifacts.mkdir()
        for index in range(7):
            path=artifacts/f'{index:03}-summary.md'
            path.write_text('artifact')
            os.utime(path,(index,index))
        self.call('--clean','--work-dir',str(self.work))
        self.assertEqual(sorted(p.name for p in artifacts.iterdir()),[f'{i:03}-summary.md' for i in range(2,7)])
        for path in self.agents.iterdir(): path.unlink()
        self.assertIn('No *.toml',self.call('--list-agents').stdout)

    def test_validation_and_missing_values(self):
        for flag in ['--mode','--agent','--spec-file','--summary-file','--thread-file','--resume-thread','--resume-file',
                     '--work-dir','--sandbox','--model','--reasoning-effort','--base','--commit','--title','--image',
                     '--timeout','--output-schema','--keep']:
            with self.subTest(flag=flag): self.call(flag,code=2)
        cases=[ ['--unknown'],['--timeout','-1'],['--timeout','1.5'],['--timeout','text'],['--keep','1'],
                ['--clean','--keep','-1'],['--structured-review'],['--no-agent','--mode','invalid'],
                ['--agent','custom','--no-agent'],['--doctor','--clean'],['--mode','review','--base','main','--uncommitted'],
                ['--resume-last','--resume-thread','id'],['--mode','review','--resume-last'],['--uncommitted'],
                ['--output-schema',str(self.root/'missing.json')],['--resume-file',str(self.root/'missing.thread')] ]
        for flags in cases:
            with self.subTest(flags=flags): self.call(*flags,code=2,task=True)
        self.thread.write_text(' \n')
        self.call('--resume-file',str(self.thread),code=2,task=True)
        self.spec.write_text('')
        self.call(code=2,task=True)

    def test_path_aliases_preserve_inputs_and_exit_status(self):
        original=self.spec.read_text()
        self.call('--summary-file',str(self.spec),task=True,code=2)
        self.assertEqual(self.spec.read_text(),original)
        alias=self.root/'alias.md'
        alias.symlink_to(self.spec)
        self.call('--summary-file',str(alias),task=True,code=2)
        self.assertEqual(self.spec.read_text(),original)
        self.call('--thread-file',str(self.spec),task=True,code=2)
        hardlink=self.root/'hardlink.md'
        os.link(self.spec,hardlink)
        self.call('--thread-file',str(hardlink),task=True,code=2)
        self.assertEqual(self.spec.read_text(),original)
        bad_thread=self.root/'thread-directory'
        bad_thread.mkdir()
        result=self.call('--thread-file',str(bad_thread),task=True,code=7,env={'MOCK_MODE':'failure'})
        self.assertIn('nested-error',result.stderr)
        self.assertIn('Cannot save thread',result.stderr)

    def test_schema_and_examples(self):
        import tomllib
        schema=json.loads((ROOT/'resources/review-schema.json').read_text())
        def strict(node):
            if not isinstance(node,dict): return
            if node.get('type')=='object':
                self.assertFalse(node['additionalProperties'])
                self.assertEqual(set(node['required']),set(node['properties']))
            for value in node.values():
                if isinstance(value,dict): strict(value)
                if isinstance(value,list):
                    for child in value: strict(child)
        strict(schema)
        for path in (ROOT/'examples/agents').glob('*.toml'):
            with path.open('rb') as handle: self.assertIn('developer_instructions',tomllib.load(handle))

unittest.main(verbosity=2)
PY
