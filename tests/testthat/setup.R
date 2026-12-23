# Copyright 2026 Observational Health Data Sciences and Informatics
#
# This file is part of PrevalentNewUser
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

eunomiaAvailable <- function() {
  identical(Sys.getenv("NOT_CRAN"), "true") &&
    requireNamespace("Eunomia", quietly = TRUE) &&
    requireNamespace("DatabaseConnector", quietly = TRUE)
}

cohortMethodAvailable <- function() {
  requireNamespace("CohortMethod", quietly = TRUE)
}
