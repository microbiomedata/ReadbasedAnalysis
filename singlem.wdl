version 1.0

workflow singlem_pipeline {
  input {
    Int n_threads = 32
    Array[File] in_fastq
    String otu_table = "otu_table.csv"
    String container = "wwood/singlem:0.20.2"
    String bbtools_container="bryce911/bbtools:39.10"
    Boolean long_reads = false
  }

  call split_reads {
    input: reads_list=in_fastq, long_reads = long_reads, container=bbtools_container
  }
  
  call pipe_task {
    input:
      n_threads = n_threads,
      r1 = split_reads.out1,
      r2 = split_reads.out2,
      otu_table = otu_table,
      long_reads = long_reads,
      container = container
  }

  call finalize_singlem {
    input:
      otu_table = pipe_task.otu_table_out,
      container = container      
  }

  output {
    File out_csv = pipe_task.otu_table_out
    File stdout = pipe_task.stdout
    File out_targeted_csv = finalize_singlem.otu_table_targeted_out
    File out_clustered_csv = finalize_singlem.otu_table_targeted_clustered_out
    File out_clustered_krona = finalize_singlem.krona_plot_out

  }
}

task split_reads {
  input {
    String container
    Array[File] reads_list
    String filename_outfile1="r1.fastq.gz"
    String filename_outfile2="r2.fastq.gz"
    String cat_reads_file="all_reads.fastq.gz"
    Boolean long_reads
  }
  command <<<
    set -euo pipefail
    cat ~{sep=" " reads_list} > ~{cat_reads_file}
    if [[ "~{long_reads}" = "true" ]]; then
      # For long reads, just copy the file to R1 and leave R2 empty
      cp ~{cat_reads_file} ~{filename_outfile1}
      touch ~{filename_outfile2}
      exit 0
    fi
    reformat.sh in=~{cat_reads_file} out=~{filename_outfile1} out2=~{filename_outfile2}
  >>>

  runtime {
    docker : container
    runtime_minutes: 1400
    memory: "60 GB"
    cpu:  16
  }

  output {
    File out1=filename_outfile1
    File out2=filename_outfile2
  }
}

task pipe_task {
  input {
    Int n_threads
    File r1
    File r2
    String otu_table
    String container
    Boolean long_reads
  }

  command <<<
      set -euo pipefail
      input=""
      if [[ "~{long_reads}" = "true" ]]; then
        # For long reads, only use forward reads
        input="--forward ~{r1}"
      else
        input="--forward ~{r1} --reverse ~{r2}"
      fi
      /bin/bash /run_via_pixi.bash singlem pipe \
      --assignment-method diamond \
      --diamond-prefilter-performance-parameters '--block-size 0.5 --target-indexed -c1' \
      --diamond-taxonomy-assignment-performance-parameters '--target-indexed -c1' \
      --threads ~{n_threads} \
      ${input} \
      --otu-table ~{otu_table} 1> stdout.txt 2>  stderr.txt && cat stderr.txt >> stdout.txt
  >>>

  output {
    File otu_table_out = otu_table
    File stdout = "stdout.txt"
  }

  runtime {
    docker: container
      runtime_minutes: 1400
      memory: "60 GB"
      cpu:  16    
  }
}


task finalize_singlem {
  input {
    String otu_table
    String container
  }

  command <<<
      # Remove off-target hits
      /bin/bash /run_via_pixi.bash singlem summarise \
      --input-otu-table ~{otu_table} \
      --output-otu-table otu_table_targeted.csv \
      --exclude-off-target-hits \
      
      # Cluster OTU table
      /bin/bash /run_via_pixi.bash singlem summarise \
      --cluster \
      --cluster-id 0.89 \
      --input-otu-table otu_table_targeted.csv \
      --output-otu-table otu_table_targeted_clustered.csv
      
      # Generate Krona plot
      /bin/bash /run_via_pixi.bash singlem summarise --input-otu-table otu_table_targeted_clustered.csv --krona otu_table_targeted_clustered.krona.html
  >>>

  output {
    File otu_table_targeted_out = "otu_table_targeted.csv"
    File otu_table_targeted_clustered_out = "otu_table_targeted_clustered.csv"
    File krona_plot_out = "otu_table_targeted_clustered.krona.html"
  }

  runtime {
    docker: container
    runtime_minutes: 1400
    memory: "60 GB"
    cpu:  16    
  }
}
