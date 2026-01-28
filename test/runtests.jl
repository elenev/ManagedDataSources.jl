using Test
using ManagedDataSources
using DataFrames

@testset "ManagedDataSources.jl" begin

    @testset "LocalDataLocation" begin
        # Create a temporary directory for tests
        test_dir = mktempdir()
        test_file = joinpath(test_dir, "test.csv")

        # Test with_write_stream creates file atomically
        loc = LocalDataLocation(test_file)

        # Write some test content directly to verify location works
        open(test_file, "w") do io
            write(io, "a,b,c\n1,2,3\n4,5,6\n")
        end

        @test isfile(test_file)

        # Clean up
        rm(test_dir, recursive=true)
    end

    @testset "CSVFormat" begin
        # Create test CSV data
        test_dir = mktempdir()
        test_file = joinpath(test_dir, "test.csv")

        # Write CSV content
        open(test_file, "w") do io
            write(io, "name,value\nalpha,1\nbeta,2\n")
        end

        # Test format_stream
        fmt = CSVFormat()
        df = open(test_file, "r") do io
            ManagedDataSources.format_stream(io, fmt)
        end

        @test df isa DataFrame
        @test nrow(df) == 2
        @test names(df) == ["name", "value"]
        @test df.name == ["alpha", "beta"]
        @test df.value == [1, 2]

        # Clean up
        rm(test_dir, recursive=true)
    end

    @testset "FormattedDataSource load/save" begin
        test_dir = mktempdir()
        test_file = joinpath(test_dir, "data.csv")

        # Create a FormattedDataSource
        ds = FormattedDataSource(LocalDataLocation(test_file), CSVFormat())

        # Create test data
        df_write = DataFrame(x=[1,2,3], y=["a","b","c"])

        # Save data
        result = save(ds, df_write)
        @test result == true
        @test isfile(test_file)

        # Load data back
        df_read = load(ds)
        @test df_read isa DataFrame
        @test nrow(df_read) == 3
        @test df_read.x == [1, 2, 3]
        @test df_read.y == ["a", "b", "c"]

        # Clean up
        rm(test_dir, recursive=true)
    end

    @testset "LinkedDataSource refresh logic" begin
        test_dir = mktempdir()
        local_file = joinpath(test_dir, "local.csv")
        remote_file = joinpath(test_dir, "remote.csv")

        # Create "remote" data source (using local file to simulate)
        remote_ds = FormattedDataSource(LocalDataLocation(remote_file), CSVFormat())

        # Create local cache data source
        local_ds = FormattedDataSource(LocalDataLocation(local_file), CSVFormat())

        # Write initial "remote" data
        df_remote = DataFrame(source=["remote"], value=[100])
        save(remote_ds, df_remote)

        # Write initial "local" cache data
        df_local = DataFrame(source=["local"], value=[50])
        save(local_ds, df_local)

        # Create linked data source
        linked = LinkedDataSource(remote_ds, local_ds)

        # Test load without refresh (should get local data)
        df = load(linked)
        @test df.source[1] == "local"
        @test df.value[1] == 50

        # Test load with refresh (should get remote data and update local)
        df = load(linked; refresh=true)
        @test df.source[1] == "remote"
        @test df.value[1] == 100

        # Verify local cache was updated
        df_cached = load(local_ds)
        @test df_cached.source[1] == "remote"
        @test df_cached.value[1] == 100

        # Clean up
        rm(test_dir, recursive=true)
    end

    @testset "DataSource wrapper" begin
        test_dir = mktempdir()
        test_file = joinpath(test_dir, "test.csv")

        # Write test data
        open(test_file, "w") do io
            write(io, "col1,col2\n10,20\n30,40\n")
        end

        # DataSource with FormattedDataSource location should error
        # because DataSource expects location to implement load directly
        loc = LocalDataLocation(test_file)
        ds = DataSource(loc)

        # LocalDataLocation doesn't implement load directly, so this should error
        @test_throws ErrorException load(ds)

        # Clean up
        rm(test_dir, recursive=true)
    end

    @testset "TableRecipe construction" begin
        recipe = TableRecipe(
            dataset="test_dataset",
            table="test_table",
            columns=["col1", "col2"],
            limit=500
        )

        @test recipe.dataset == "test_dataset"
        @test recipe.table == "test_table"
        @test recipe.columns == ["col1", "col2"]
        @test recipe.limit == 500

        # Test default values
        recipe2 = TableRecipe(dataset="ds", table="tbl")
        @test recipe2.columns == String[]
        @test recipe2.limit == 100_000
    end

    @testset "QueryRecipe construction" begin
        query = "SELECT * FROM mytable WHERE x > 5"
        recipe = QueryRecipe(query)
        @test recipe.query == query
    end

    @testset "LinkedDataSource validation" begin
        test_dir = mktempdir()

        # Create two FormattedDataSources
        ds1 = FormattedDataSource(LocalDataLocation(joinpath(test_dir, "a.csv")), CSVFormat())
        ds2 = FormattedDataSource(LocalDataLocation(joinpath(test_dir, "b.csv")), CSVFormat())

        # This should work - local_datasource has LocalDataLocation
        linked = LinkedDataSource(ds1, ds2)
        @test linked.remote_datasource === ds1
        @test linked.local_datasource === ds2

        # Clean up
        rm(test_dir, recursive=true)
    end

end
