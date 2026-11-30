pipeline {
  agent any
  parameters {
    string(name: 'FEATURE_ID', description: 'Feature to run pipeline for')
  }
  environment {
    DIDIO_CI = '1'
    ANTHROPIC_API_KEY = credentials('anthropic-api-key')
  }
  stages {
    stage('Setup') {
      steps {
        sh 'didio version'
      }
    }
    stage('Pipeline') {
      steps {
        sh "didio run-pipeline ${params.FEATURE_ID} --skip-handler"
      }
    }
    stage('Results') {
      steps {
        sh "didio cicd results ${params.FEATURE_ID}"
      }
    }
  }
  post {
    always {
      archiveArtifacts 'logs/agents/pipeline-*.state.json'
    }
  }
}
