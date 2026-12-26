terraform {
  required_version = ">= 1.6"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 6.0"
    }
  }

  # stateはGCSに置き、ローカルとCIで共有できるようにする。
  # バケット自体はこのTerraformの管理外で、README.mdの手順で先に作成する（自身のstate置き場を自身で管理すると循環するため）。
  backend "gcs" {
    bucket = "voip-env-tfstate"
    prefix = "infra"
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}
