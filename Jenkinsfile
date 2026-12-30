pipeline {
    agent { label 'linux' }
    options {
        disableConcurrentBuilds()
        timeout(time: 30, unit: 'MINUTES')
        skipDefaultCheckout(true)
    }
    parameters {
        string(name: 'RUN_ID', defaultValue: '', description: 'ID de la ejecución de Prim POS Desktop')
    }
    stages {
        stage('Identificar ejecución') {
            steps {
                script {
                    if (!(params.RUN_ID ==~ /[1-9][0-9]*/)) {
                        error('Se requiere el ID numérico de la ejecución de GitHub Actions')
                    }
                }
                deleteDir()
                checkout scm
            }
        }
        stage('Descargar y validar Windows y Linux') {
            steps {
                withCredentials([usernamePassword(credentialsId: 'prim-github-read', usernameVariable: 'GH_APP', passwordVariable: 'GH_TOKEN')]) {
                    sh 'python3 ci/primpos.py'
                }
            }
        }
        stage('Publicar en primware.net') {
            steps {
                withCredentials([
                    usernamePassword(credentialsId: 'prim-github-read', usernameVariable: 'GH_APP', passwordVariable: 'GH_TOKEN'),
                    usernamePassword(credentialsId: 'prim-wordpress-api', usernameVariable: 'WP_USER', passwordVariable: 'WP_PASSWORD'),
                    file(credentialsId: 'prim-manifest-key', variable: 'SIGNING_KEY')
                ]) {
                    sh 'python3 ci/publish.py'
                }
            }
        }
    }
    post {
        always {
            deleteDir()
        }
    }
}
