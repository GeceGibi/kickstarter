import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kickstarter/features/runner/models/models.dart';
import 'package:kickstarter/features/runner/repos/repos.dart';

void main() {
  group('ContainerPolicy validation', () {
    test('accepts valid IPv4:port targets and rejects malformed inputs', () {
      expect(ContainerPolicy.isValidTarget('100.80.71.16:5432'), isTrue);
      expect(ContainerPolicy.isValidTarget('100.84.216.95:5000'), isTrue);
      expect(ContainerPolicy.isValidTarget('10.0.0.1:80'), isTrue);

      expect(ContainerPolicy.isValidTarget('100.80.71.16'), isFalse);
      expect(ContainerPolicy.isValidTarget('999.0.0.1:5432'), isFalse);
      expect(ContainerPolicy.isValidTarget('100.80.71.16:70000'), isFalse);
      expect(ContainerPolicy.isValidTarget('100.80.71.16:5432; rm -rf /'), isFalse);
    });

    test('validates Docker memory and shm size literals', () {
      expect(ContainerPolicy.isValidSize(''), isTrue);
      expect(ContainerPolicy.isValidSize('512m'), isTrue);
      expect(ContainerPolicy.isValidSize('2g'), isTrue);
      expect(ContainerPolicy.isValidSize('1g --privileged'), isFalse);
    });
  });

  group('PathsRepo unified sandbox generation', () {
    late Directory tempDir;
    late PathsRepo repo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('kickstarter_sandbox_');
      repo = PathsRepo(baseDir: tempDir.path);
    });

    tearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('persists optional containerized worker config and generates egress-guarded compose', () async {
      final workerFile = File('${tempDir.path}/akaryakit/run-scheduler.sh');
      await workerFile.parent.create(recursive: true);
      await workerFile.writeAsString('#!/bin/zsh\necho ok\n');

      final item = ServiceItem(
        id: workerFile.path,
        kind: .worker,
        path: workerFile.path,
        displayName: 'Akaryakit',
        args: const ['--flush-cache'],
        env: const {'API_KEY': 'super-secret'},
        restartDelaySeconds: 15,
        containerConfig: const WorkerContainerConfig(
          enabled: true,
          runtime: .pythonBrowser,
          policy: ContainerPolicy(
            allowedTargets: ['100.80.71.16:5432', '100.80.71.16:24001'],
            allowHostAccess: false,
            memoryLimit: '1g',
            shmSize: '256m',
          ),
        ),
      );

      await repo.writeWorkers([item]);
      final sandboxDir = await repo.writeWorkerSandbox(item);

      final compose = await File('$sandboxDir/docker-compose.yml').readAsString();
      expect(compose, contains('image: ks-egress-guard:latest'));
      expect(compose, contains('network_mode: "service:egress"'));
      expect(compose, contains('cap_drop:\n      - ALL'));
      expect(compose, contains('100.80.71.16:5432,100.80.71.16:24001'));
      expect(compose, contains('KS_ALLOW_HOST: "false"'));
      expect(compose, isNot(contains('host.docker.internal:host-gateway')));
      expect(compose, contains('ks-sandbox-python-browser:latest'));
      expect(compose, contains('CONTAINERIZED: "true"'));
      expect(compose, contains('KS_RUNTIME: "python-browser"'));
      expect(compose, contains('KS_TARGET_FILE: "run-scheduler.sh"'));
      expect(compose, contains('worker-venv:/workspace/.venv'));

      final envStat = await File('$sandboxDir/.env').stat();
      expect(envStat.mode & 0x1FF, 0x180); // 0600

      final reloaded = await repo.readWorkers();
      expect(reloaded, hasLength(1));
      expect(reloaded.first.isContainerizedWorker, isTrue);
      expect(reloaded.first.containerConfig.runtime, SandboxRuntime.pythonBrowser);
      expect(
        reloaded.first.containerConfig.policy.allowedTargets,
        ['100.80.71.16:5432', '100.80.71.16:24001'],
      );
      expect(reloaded.first.containerConfig.policy.allowHostAccess, isFalse);
    });

    test('generates egress-guarded Docker Runner stack with auto-included registry and opt-in host access', () async {
      const cfg = DockerRunnerConfig(
        name: 'mn-saas',
        scope: .org,
        target: 'MN-SaaS',
        token: 'ghp_testtoken',
        registry: '100.80.71.16:5000',
        policy: ContainerPolicy(
          allowedTargets: ['100.80.71.16:24020'],
          allowHostAccess: true,
        ),
      );

      await repo.writeRunner(cfg);
      final compose = await File(repo.runnerComposePath('mn-saas')).readAsString();

      expect(compose, contains('image: ks-egress-guard:latest'));
      expect(compose, contains('KS_ALLOW_DIND: "true"'));
      expect(compose, contains('100.80.71.16:24020,100.80.71.16:5000'));
      expect(compose, contains('KS_ALLOW_HOST: "true"'));
      expect(compose, contains('host.docker.internal:host-gateway'));
      expect(compose, contains('dind-egress-entrypoint.sh'));
      expect(compose, contains('CONTAINERIZED: "true"'));
      expect(compose, contains('KS_RUNTIME: "runner"'));
      expect(compose, contains('network_mode: "service:egress"'));

      final meta = await File(repo.runnerMetadataPath('mn-saas')).readAsString();
      expect(meta, isNot(contains('ghp_testtoken')));
    });
  });
}
